import '../ble/ble_formatter.dart';
import '../core/config.dart';
import '../core/logger.dart';
import '../data/api_client.dart';
import '../data/models.dart';
import 'command_util.dart';
import 'rssi_day_check.dart';
import 'test_runner.dart';

/// 发货前整备：把设备设成「开机自动录音」，重启一次让配置生效，
/// 然后确认它真的在录、4G 信号够好，最后下发蓝牙格式化。
///
/// 流程（每一步都可勾选）：
///   0 设备是否在线
///   1 下发开启开机录音（切换录音模式 REC_ONLINE）
///   2 下发重启（不等回执，设备会当场重启）
///   3 等待重启（默认 10 秒，可配）
///   4 检查是否在录音（轮询 002 心跳里的 recordStatus）
///   5 4G 信号强度
///   6 最近一天 4G 最高
///   7 下发蓝牙格式化指令（BLE 直连，等 FF55AA001401 回包）
class ShipRunner {
  ShipRunner({
    required this.api,
    required this.config,
    required this.onStep,
    required this.onLog,
  });

  final ApiClient api;
  final ShipConfig config;
  final void Function(int index, TestStepState state) onStep;
  final void Function(String message) onLog;

  static const stepNames = [
    '设备是否在线',
    '下发开启开机录音',
    '下发重启',
    '等待重启',
    '检查是否在录音',
    '4G 信号强度',
    '最近一天4G最高',
    '下发蓝牙格式化指令',
  ];

  /// 蓝牙格式化那一步的下标。
  static const int bluetoothStepIndex = 7;

  Future<BatchItemResult> run({
    required String sn,
    required List<bool> enabled,
  }) async {
    final states = List.generate(
      stepNames.length,
      (i) => TestStepState(stepNames[i], enabled: enabled[i]),
    );
    void emit(int i,
        {StepStatus? status,
        String? detail,
        int? countdown,
        bool clearCountdown = false}) {
      final s = states[i];
      if (status != null) s.status = status;
      if (detail != null) s.detail = detail;
      if (clearCountdown) {
        s.countdown = null;
      } else if (countdown != null) {
        s.countdown = countdown;
      }
      onStep(i, s);
    }

    var failed = false;
    String failReason = '';
    DeviceInfo? device;
    var recordStatus = -1;
    BleFormatResult? bleResult;

    for (var i = 0; i < states.length; i++) {
      if (failed) {
        emit(i, status: StepStatus.skipped, detail: '前置步骤失败，已跳过');
        continue;
      }
      if (!states[i].enabled) {
        emit(i, status: StepStatus.skipped, detail: '未勾选，不参与判定');
        continue;
      }
      emit(i, status: StepStatus.running, detail: '执行中…');
      try {
        switch (i) {
          case 0:
            device = await api.queryDevice(sn);
            final age = device.heartbeatAgeMinutes;
            if (device.heartbeat[PlatformField.onlineStatus] == OnlineStatus.never) {
              emit(i,
                  status: StepStatus.fail,
                  detail: '平台标记该设备离线（onlineStatus=2），请检查设备电源与 4G 网络');
              failed = true;
              failReason = '设备离线（平台标记）';
            } else if (age < 0) {
              emit(i,
                  status: StepStatus.fail,
                  detail: '没有查到任何心跳记录，设备可能从未联网或 SM 码不属于本平台');
              failed = true;
              failReason = '无心跳记录';
            } else if (age > 5) {
              emit(i,
                  status: StepStatus.fail,
                  detail: '最新心跳是 $age 分钟前，超过 5 分钟，判定离线。');
              failed = true;
              failReason = '心跳 $age 分钟前，已离线';
            } else {
              emit(i,
                  status: StepStatus.pass,
                  detail: '在线 | deviceId=${device.deviceId} | 租户=${device.tenantId} | '
                      '最新心跳 $age 分钟前');
            }
            break;
          case 1:
            // 开机录音 = 切换录音模式 + REC_ONLINE（recordMode=1）。
            final r = await sendAndAck(
              api: api,
              device: device!,
              sn: sn,
              command: '切换录音模式',
              params: '{"recordMode":"REC_ONLINE"}',
            );
            if (r.success) {
              emit(i,
                  status: StepStatus.pass,
                  detail: '已切换为开机录音（REC_ONLINE）| 平台=${r.outcome.platformName}');
            } else {
              emit(i, status: StepStatus.fail, detail: r.error ?? '设置开机录音失败');
              failed = true;
              failReason = r.error ?? '设置开机录音失败';
            }
            break;
          case 2:
            // 重启指令不等回执：设备收到就当场重启，ACK 基本来不及回，
            // 等 40 秒只会白等并误判失败。这里只认「平台是否收下这条指令」。
            final d = device!;
            final baseline =
                await api.latestCommandId(sn: sn, visitTenantId: d.tenantId);
            final outcome = await api.sendStandardCommand(
              deviceId: d.deviceId,
              command: '重启',
              visitTenantId: d.tenantId,
              sn: sn,
              baselineId: baseline,
            );
            if (outcome.rejected) {
              final why = outcome.rejectReason ?? '指令没能送到设备';
              emit(i, status: StepStatus.fail, detail: why);
              failed = true;
              failReason = why;
            } else {
              emit(i,
                  status: StepStatus.pass,
                  detail: '重启指令已下发（设备正在重启，不等回执）| '
                      '平台=${outcome.platformName}');
            }
            break;
          case 3:
            final sec = config.rebootWaitSeconds;
            if (sec <= 0) {
              emit(i, status: StepStatus.pass, detail: '配置为 0 秒，不等待');
              break;
            }
            for (var remain = sec; remain > 0; remain--) {
              emit(i,
                  status: StepStatus.running,
                  detail: '等待设备重启并重新联网…',
                  countdown: remain);
              await Future<void>.delayed(const Duration(seconds: 1));
            }
            emit(i,
                clearCountdown: true,
                status: StepStatus.pass,
                detail: '已等待 $sec 秒');
            break;
          case 4:
            // recordStatus 只存在于 002 完整报文里，重启后设备要先联网再上报，
            // 所以固定等 10 秒往往拿不到，这里边等边查。
            final deadline = DateTime.now()
                .add(Duration(seconds: config.recordCheckTimeoutSeconds));
            var waited = 0;
            var lastErr = '';
            var got = false;
            DeviceInfo? last;
            while (DateTime.now().isBefore(deadline)) {
              try {
                last = await api.queryDevice(sn);
                device = last;
                recordStatus = last.recordStatus;
                lastErr = '';
              } catch (e) {
                lastErr = '$e';
                recordStatus = -1;
              }
              if (recordStatus == 1) {
                got = true;
                break;
              }
              emit(i,
                  status: StepStatus.running,
                  detail: recordStatus == 0
                      ? '设备已联网，但还没开始录音（recordStatus=0），继续等…已等 ${waited}s'
                      : '等待心跳上报录音状态…已等 ${waited}s'
                          '${lastErr.isEmpty ? '' : '（$lastErr）'}');
              await Future<void>.delayed(const Duration(seconds: 5));
              waited += 5;
            }
            if (got) {
              emit(i,
                  status: StepStatus.pass,
                  detail: '设备正在录音（recordStatus=1）| 用了 ${waited}s'
                      '${last?.firmware.isNotEmpty == true ? ' | 固件 ${last!.firmware}' : ''}');
            } else if (recordStatus == 0) {
              emit(i,
                  status: StepStatus.fail,
                  detail: '等了 ${config.recordCheckTimeoutSeconds} 秒，设备仍未开始录音'
                      '（recordStatus=0）。\n'
                      '→ 开机录音配置可能没生效（REC_ONLINE 没落地），或设备录音模块异常。');
              failed = true;
              failReason = '重启后未开始录音';
            } else {
              emit(i,
                  status: StepStatus.fail,
                  detail: '等了 ${config.recordCheckTimeoutSeconds} 秒都没拿到录音状态'
                      '（心跳里没有 recordStatus）。\n'
                      '${lastErr.isEmpty ? '设备可能还没重新连上 4G/MQTT。' : '最后错误：$lastErr'}');
              failed = true;
              failReason = '重启后拿不到录音状态';
            }
            break;
          case 5:
            var cur = device;
            if (cur == null || !cur.hasFullHeartbeat) {
              try {
                cur = await api.queryDevice(sn);
                device = cur;
              } catch (_) {}
            }
            final rssi = cur?.rssiValue;
            if (rssi == null) {
              emit(i, status: StepStatus.fail, detail: '心跳报文里没有 4g_rssi 字段，取不到信号强度');
              failed = true;
              failReason = '无 4g_rssi';
              break;
            }
            final grade = rssi.clamp(0, 31).toInt();
            if (grade >= config.rssiThreshold) {
              emit(i,
                  status: StepStatus.pass,
                  detail: '信号 $grade/31 ≥ ${config.rssiThreshold} 档（信号良好）');
            } else {
              emit(i,
                  status: StepStatus.fail,
                  detail: '信号 $grade/31 < ${config.rssiThreshold} 档，信号偏弱');
              failed = true;
              failReason = '4G 信号 $grade/31 < ${config.rssiThreshold}';
            }
            break;
          case 6:
            emit(i,
                status: StepStatus.running,
                detail:
                    '查询最近 24 小时历史 4G 信号（出现 >${config.rssiDayThreshold} 即通过）…');
            final dayCheck = await checkRssiDayPeak(
              api: api,
              sn: sn,
              threshold: config.rssiDayThreshold,
            );
            if (dayCheck.passed) {
              emit(i, status: StepStatus.pass, detail: dayCheck.detail);
            } else {
              emit(i, status: StepStatus.fail, detail: dayCheck.detail);
              failed = true;
              failReason = dayCheck.failReason;
            }
            break;
          case 7:
            // 蓝牙格式化走 BLE 直连：平台指令白名单里没有这条，
            // 实测「蓝牙格式化/格式化蓝牙/蓝牙恢复出厂」下发给平台都被拒。
            // 每台的蓝牙名就是它的 SM 码，所以按 sn 扫就一定连对这台。
            // 协议：发 FF55AA0014 / 等回 FF55AA001401 / 超时 65s。
            // 「等待回包」没勾时：发完就走，不等那 60 多秒。
            final r = await BleFormatter.format(
              targetName: sn,
              scanTimeoutSeconds: config.bleScanTimeoutSeconds,
              timeoutSeconds: config.bleTimeoutSeconds,
              waitReply: config.bleWaitReply,
              onLog: (m) => emit(i, status: StepStatus.running, detail: m),
            );
            bleResult = r;
            if (r.ok) {
              emit(i,
                  status: StepStatus.pass,
                  detail: r.waitedReply
                      ? '格式化完成 | ${r.mac} | 回包 ${r.replyHex} | '
                          '用了 ${(r.elapsedMs / 1000).toStringAsFixed(1)}s'
                      : '指令已下发（不等回包）| ${r.mac} | '
                          '用了 ${(r.elapsedMs / 1000).toStringAsFixed(1)}s');
            } else {
              emit(i, status: StepStatus.fail, detail: r.message);
              failed = true;
              failReason = '蓝牙格式化失败：${r.message.split('\n').first}';
            }
            break;
        }
      } catch (e) {
        AppLogger.instance.error('发货步骤「${states[i].name}」异常：$e');
        emit(i, status: StepStatus.fail, detail: '$e');
        failed = true;
        failReason = '$e';
      }
    }

    // 蓝牙那一步现在参与判定（回包 FF55AA001401 才算过），
    // 未勾选时按「跳过」处理，不影响 PASS。
    final passed = !failed &&
        states
            .where((s) => s.enabled)
            .every((s) => s.status == StepStatus.pass);

    final summary = passed
        ? 'PASS | 开机录音已生效 | 录音状态 ${recordStatus == 1 ? '在录' : recordStatus} | '
            '信号 ${device?.signalLabel ?? '-'}'
            '${bleResult == null ? '' : (bleResult.waitedReply ? ' | 格式化完成' : ' | 格式化指令已下发')}'
        : 'FAIL | $failReason';
    final detail = StringBuffer()
      ..writeln('固件 ${device?.firmware ?? '-'} | 电量 ${device?.remainPower ?? '-'}% | '
          'IMEI ${device?.imei ?? '-'}')
      ..writeln('recordStatus=$recordStatus（1=录音中，0=未录音）');
    final ble = bleResult;
    if (ble != null) {
      detail.writeln('蓝牙格式化：${ble.ok ? (ble.waitedReply ? '通过' : '已下发') : '失败'} | '
          '${ble.mac.isEmpty ? '-' : ble.mac} | '
          '回包 ${ble.replyHex.isEmpty ? (ble.waitedReply ? '-' : '未等回包') : ble.replyHex} | '
          '用时 ${(ble.elapsedMs / 1000).toStringAsFixed(1)}s');
    }

    onLog(passed ? '发货整备 $sn 通过' : '发货整备 $sn 失败：$failReason');
    return BatchItemResult(
      sn: sn,
      passed: passed,
      summary: summary,
      detail: detail.toString().trim(),
      finishedAt: DateTime.now(),
    );
  }
}

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../core/config.dart';
import '../core/logger.dart';
import '../data/api_client.dart';
import '../data/models.dart';
import 'audio_service.dart';
import 'command_util.dart';
import 'rssi_day_check.dart';
import 'test_runner.dart';

/// 老化验收：设备自己在循环放「2 秒静音 + 1 秒 1kHz」，
/// 我们不需要放音、也不需要开/关录音造音频，直接去云端翻最近的整段录音来分析。
///
/// 流程（每一步都可勾选）：
///   0 设备是否在线
///   1 下发结束录音（清场）
///   2 读取心跳报文（dataType=002，含 4G/录音状态）
///   3 4G 信号强度
///   4 最近一天 4G 最高
///   5 找录音并分析（不合格就换下一条，最多 N 次）
///   6 下发结束录音（收尾，即使前面失败也执行）
class AgingRunner {
  AgingRunner({
    required this.api,
    required this.config,
    required this.onStep,
    required this.onLog,
    this.onAudioReady,
  });

  final ApiClient api;
  final AgingConfig config;
  final void Function(int index, TestStepState state) onStep;
  final void Function(String message) onLog;

  /// 判定音频准备好时立刻回调（path, 说明）。
  ///
  /// 步骤表在音频分析这一步一显示「通过/失败」就要能点开试听，
  /// 不能等整台跑完（后面还有收尾结束录音那一脚）。
  final void Function(String path, String caption)? onAudioReady;

  /// 「找录音并分析」这一步的下标：只有它允许点状态试听。
  static const int audioStepIndex = 5;

  static const stepNames = [
    '设备是否在线',
    '下发结束录音（清场）',
    '读取心跳报文',
    '4G 信号强度',
    '最近一天4G最高',
    '找录音并分析',
    '下发结束录音',
  ];

  /// 「下发结束录音」收尾步的下标：它是**必跑**的，前置失败也要执行。
  static const int cleanupStepIndex = 6;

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
    AudioAnalysisResult? analysis;
    RecordingInfo? usedRec;
    final triedLog = <String>[];
    var triedCount = 0;

    /// 判定用的那段音频（通过 = 合格那条；失败 = 最后一条）。
    ///
    /// **只留分析用的前 N 秒（默认 20s）WAV**，整段 300 秒原文件分析完就删：
    /// 现场只想听判断依据那一段，放 5 分钟没意义还占空间。
    File? keepAudio;
    String keepCaption = '';

    for (var i = 0; i < states.length; i++) {
      // 收尾步永远执行：设备可能还在录音，不清掉会影响下一台/下一轮。
      final isCleanup = i == cleanupStepIndex;
      if (failed && !isCleanup) {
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
                  detail: '最新心跳是 $age 分钟前，超过 5 分钟，判定离线。\n请让设备重新上电/连上 4G 后重试。');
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
            final r = await sendAndAck(
              api: api,
              device: device!,
              sn: sn,
              command: '结束录音',
            );
            if (r.success) {
              emit(i,
                  status: StepStatus.pass,
                  detail: '设备已停止录音（清场完成）| 平台=${r.outcome.platformName}');
            } else {
              emit(i, status: StepStatus.fail, detail: r.error ?? '结束录音失败');
              failed = true;
              failReason = r.error ?? '结束录音失败';
            }
            break;
          case 2:
            var d = device!;
            var ageSec = d.fullHeartbeatAgeSeconds;
            var waited = 0;
            while ((!d.hasFullHeartbeat || ageSec > 300) && waited < 40) {
              emit(i,
                  status: StepStatus.running,
                  detail: '等待设备上报完整心跳报文…已等 ${waited}s（数据 39~211 秒一条）');
              await Future<void>.delayed(const Duration(seconds: 5));
              waited += 5;
              d = await api.queryDevice(sn);
              device = d;
              ageSec = d.fullHeartbeatAgeSeconds;
            }
            if (!d.hasFullHeartbeat) {
              emit(i,
                  status: StepStatus.fail,
                  detail: '没找到完整心跳报文（dataType=002），设备只上报了精简心跳（001，不含 4G 信号）。');
              failed = true;
              failReason = '没有 002 完整心跳';
            } else if (ageSec > 300) {
              emit(i,
                  status: StepStatus.fail,
                  detail: '最近一条完整心跳是 ${ageSec ~/ 60} 分 ${ageSec % 60} 秒前，超过 5 分钟。');
              failed = true;
              failReason = '002 心跳已过期';
            } else {
              AppLogger.instance.info('老化｜心跳报文（${ageSec}s 前）：${d.rawPayload}');
              emit(i,
                  status: StepStatus.pass,
                  detail: '完整报文 ${ageSec}s 前 | 信号 ${d.signalLabel} 档 | '
                      '电量 ${d.remainPower}% | 固件 ${d.firmware}'
                      '${d.recordStatus >= 0 ? ' | 录音状态 ${d.recordStatus}' : ''}');
            }
            break;
          case 3:
            var cur = device!;
            if (!cur.hasFullHeartbeat) {
              cur = await api.queryDevice(sn);
              device = cur;
            }
            final rssi = cur.rssiValue;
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
          case 4:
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
          case 5:
            final cur = device!;
            final sinceMs = DateTime.now().millisecondsSinceEpoch -
                config.recentHours * 3600 * 1000;
            emit(i, status: StepStatus.running, detail: '拉取最近录音列表…');
            final list = await api.queryRecordings(
              sn,
              tenantId: cur.tenantId,
              pageSize: 100,
            );
            // 只认「这几小时内开始录的 + 时长接近整段」的音频。
            // 必须用 startTime：实测有 4 月录制、12 月补传的记录，
            // 按 createTime/uploadTime 筛会把几个月前的旧音频当成新录音。
            final cands = list
                .where((r) =>
                    r.durationSec >= config.recordMinSec &&
                    r.durationSec <= config.recordMaxSec &&
                    r.startTime >= sinceMs)
                .toList()
              ..sort((a, b) => b.startTime.compareTo(a.startTime));

            if (cands.isEmpty) {
              final hint = list.isEmpty
                  ? '该设备没有任何录音'
                  : '最近 ${list.length} 条里没有 ${config.recentHours} 小时内、'
                      '${config.recordMinSec}~${config.recordMaxSec} 秒的录音';
              emit(i, status: StepStatus.fail, detail: '$hint。\n请确认设备正在老化放音、且录音能正常上传。');
              failed = true;
              failReason = hint;
              break;
            }

            final attempts = config.maxAttempts.clamp(1, 5);
            final temp = await getTemporaryDirectory();
            for (var k = 0; k < attempts && k < cands.length; k++) {
              final rec = cands[k];
              triedCount = k + 1;
              // 最后一次尝试（或最后一条候选）无论成败都留下音频给现场试听。
              final isLastTry = k + 1 >= attempts || k + 1 >= cands.length;
              emit(i,
                  status: StepStatus.running,
                  detail: '第 ${k + 1}/$attempts 次：录音 #${rec.id}'
                      '（${rec.durationSec}s，${_ago(rec.startTime)}）下载中…');
              final f = File(
                  '${temp.path}/AGING_${sn}_${rec.id}.${_ext(rec.fileName)}');
              // 试听只放分析用的那一段（默认 20 秒），不是整段 5 分钟。
              final clip = File(
                  '${temp.path}/AGING_${sn}_${rec.id}_${config.clipSeconds}s.wav');
              var keepFile = false;
              var passedThisTry = false;
              AudioAnalysisResult? got;

              try {
                await api.downloadAudio(
                  audioId: rec.id,
                  tenantId: cur.tenantId,
                  output: f,
                );
                final a = await AudioService.instance.analyzeFile(
                  f,
                  limitSeconds: config.clipSeconds,
                  analysisSeconds: config.clipSeconds,
                  writeClipPath: clip.path,
                  noise: config.noise,
                );
                got = a;
                final ns = a.noise;
                final noiseBad = ns != null && !ns.ok;
                // 指标达标但底噪超标（沙沙声/单频干扰）也算这条不合格。
                final label = !a.hasSignal
                    ? '无声'
                    : (ns != null && !ns.ok)
                        ? '指标 ${a.metric.toStringAsFixed(3)}，但${ns.reasons.join('；')}'
                        : '指标 ${a.metric.toStringAsFixed(3)}'
                            '${ns == null ? '' : '，${ns.summary}'}';
                triedLog.add('#${rec.id} $label');
                if (a.hasSignal &&
                    a.metric >= config.audioThreshold &&
                    !noiseBad) {
                  analysis = a;
                  usedRec = rec;
                  keepFile = true;
                  passedThisTry = true;
                  keepCaption = '录音 #${rec.id} · 前${config.clipSeconds}s'
                      ' · $label · 峰值 ${a.peakFrequency.toStringAsFixed(0)}Hz';
                } else if (isLastTry) {
                  keepFile = true;
                  keepCaption =
                      '录音 #${rec.id} · 前${config.clipSeconds}s · $label（未通过）';
                }
              } catch (e) {
                triedLog.add('#${rec.id} 下载/分析失败');
              }

              // 定下要留的音频：优先留裁好的 WAV（20 秒），裁失败才退回整段。
              if (keepFile) {
                if (await clip.exists() && await clip.length() > 2048) {
                  keepAudio = clip;
                  // 整段 5 分钟原文件没用了，删掉省空间（一台一条会堆几十 MB）。
                  if (await f.exists()) {
                    try {
                      await f.delete();
                    } catch (_) {}
                  }
                } else {
                  keepAudio = f;
                }
                onAudioReady?.call(keepAudio.path, keepCaption);
              } else {
                for (final x in [clip, f]) {
                  if (await x.exists()) {
                    try {
                      await x.delete();
                    } catch (_) {}
                  }
                }
              }

              if (passedThisTry) {
                final a = got!;
                emit(i,
                    status: StepStatus.pass,
                    detail: '录音 #${rec.id}（${rec.durationSec}s）通过：'
                        '指标 ${a.metric.toStringAsFixed(3)} ≥ ${config.audioThreshold}'
                        ' | 峰值 ${a.peakFrequency.toStringAsFixed(0)}Hz'
                        ' | 第 ${k + 1} 次尝试（点「通过」试听这 ${config.clipSeconds}s）');
                break;
              }
              if (!isLastTry) {
                final why = got == null
                    ? '下载/分析失败'
                    : (got.hasSignal
                        ? '指标 ${got.metric.toStringAsFixed(3)}'
                        : '无声');
                emit(i,
                    status: StepStatus.running,
                    detail: '第 ${k + 1} 次未通过（录音 #${rec.id} $why），换下一条…');
              }
            }
            if (analysis == null) {
              emit(i,
                  status: StepStatus.fail,
                  detail: '尝试 $triedCount 条录音都不合格：\n${triedLog.join('\n')}\n'
                      '→ 判定标准：指标 ≥ ${config.audioThreshold}（1kHz 能量占比）'
                      '${config.noiseCheck ? '；底噪 < ${config.noiseFloorDbfs.toStringAsFixed(0)} dBFS'
                          '、信噪比 ≥ ${config.noiseMinSnrDb.toStringAsFixed(0)} dB' : ''}。\n'
                      '请确认老化音源在放 1kHz、且喇叭对着设备麦克风；'
                      '有底噪提示时查麦克风密封/屏蔽或环境噪声。\n'
                      '${keepAudio == null ? '（没有留下音频）' : '（点这一步的「失败」试听最后一条录音的前 ${config.clipSeconds}s）'}');
              failed = true;
              failReason = '录音分析未通过（${triedLog.join(' / ')}）';
            }
            break;
          case 6:
            // 收尾：不管前面成没成，都把录音停掉，避免影响下一台设备。
            if (device == null) {
              emit(i, status: StepStatus.skipped, detail: '没有设备信息，无法下发');
              break;
            }
            final r = await sendAndAck(
              api: api,
              device: device,
              sn: sn,
              command: '结束录音',
            );
            if (r.success) {
              emit(i,
                  status: StepStatus.pass,
                  detail: '已停止录音（收尾完成）| 平台=${r.outcome.platformName}');
            } else {
              emit(i,
                  status: StepStatus.fail,
                  detail: r.error ?? '结束录音失败');
              // 收尾失败不影响主判定，但要在结果里体现。
              if (!failed) {
                failed = true;
                failReason = r.error ?? '收尾结束录音失败';
              }
            }
            break;
        }
      } catch (e) {
        AppLogger.instance.error('老化步骤「${states[i].name}」异常：$e');
        emit(i, status: StepStatus.fail, detail: '$e');
        failed = true;
        failReason = '$e';
      }
    }

    final passed = !failed &&
        states
            .where((s) => s.enabled)
            .every((s) => s.status == StepStatus.pass);

    final metric = analysis?.metric ?? 0;
    final peak = analysis?.peakFrequency ?? 0;
    final summary = passed
        ? 'PASS | 录音#${usedRec?.id ?? '-'} 指标 ${metric.toStringAsFixed(3)} | '
            '峰值 ${peak.toStringAsFixed(0)}Hz | 信号 ${device?.signalLabel ?? '-'}'
        : 'FAIL | $failReason';
    final detail = StringBuffer()
      ..writeln('固件 ${device?.firmware ?? '-'} | 电量 ${device?.remainPower ?? '-'}% | '
          'IMEI ${device?.imei ?? '-'}')
      ..writeln('录音轮次：${triedLog.isEmpty ? '未尝试' : triedLog.join(' / ')}');
    if (usedRec != null) {
      detail.writeln('采用录音 #${usedRec.id}（${usedRec.durationSec}s，'
          '开始于 ${_fmt(usedRec.startTime)}）');
    }
    if (keepCaption.isNotEmpty) {
      detail.writeln('判定音频：$keepCaption'
          '（步骤表点这一步的「通过/失败」直接试听）');
    }

    onLog(passed ? '老化验收 $sn 通过' : '老化验收 $sn 失败：$failReason');
    return BatchItemResult(
      sn: sn,
      passed: passed,
      summary: summary,
      detail: detail.toString().trim(),
      audioMetric: metric,
      peakFrequency: peak,
      finishedAt: DateTime.now(),
      audioPath: keepAudio?.path,
      audioCaption: keepCaption.isEmpty ? null : keepCaption,
    );
  }

  String _ext(String name) {
    final i = name.lastIndexOf('.');
    return i >= 0 ? name.substring(i + 1) : 'ogg';
  }

  String _fmt(int ms) {
    if (ms <= 0) return '-';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  String _ago(int ms) {
    if (ms <= 0) return '时间未知';
    final diff = DateTime.now().millisecondsSinceEpoch - ms;
    if (diff < 0) return '刚刚';
    final min = diff ~/ 60000;
    if (min < 60) return '$min 分钟前';
    final h = min ~/ 60;
    if (h < 48) return '$h 小时前';
    return '${h ~/ 24} 天前';
  }
}

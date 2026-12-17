import 'dart:async';
import 'dart:math' as math;

import '../core/logger.dart';
import '../data/api_client.dart';
import '../data/models.dart';

/// 整批设备指令下发支持的标准指令（与「一台设备指令下发」一致）。
class BatchCommandOption {
  const BatchCommandOption({
    required this.key,
    required this.label,
    required this.command,
    this.params = '',
  });

  final String key;
  final String label;

  /// 下发到 `/iot/my-device/send-command` 的 `command`。
  final String command;

  /// 下发到 `/iot/my-device/send-command` 的 `params`（JSON 字符串或空串）。
  final String params;
}

/// 批量指令选项：下发录音 / 结束录音 / 开机录音 / 开机不录音 / 关机 / 关机重启。
const List<BatchCommandOption> batchCommandOptions = [
  BatchCommandOption(
    key: 'start',
    label: '下发录音（开始录音）',
    command: '开始录音',
  ),
  BatchCommandOption(
    key: 'stop',
    label: '结束录音',
    command: '结束录音',
  ),
  BatchCommandOption(
    key: 'online',
    label: '开机录音（REC_ONLINE）',
    command: '切换录音模式',
    params: '{"recordMode":"REC_ONLINE"}',
  ),
  BatchCommandOption(
    key: 'offline',
    label: '开机不录音（REC_OFFLINE）',
    command: '切换录音模式',
    params: '{"recordMode":"REC_OFFLINE"}',
  ),
  BatchCommandOption(
    key: 'poweroff',
    label: '关机',
    command: '关机',
  ),
  BatchCommandOption(
    key: 'reboot',
    label: '关机重启',
    command: '重启',
  ),
];

/// 整批指令下发所处阶段。
enum BatchCommandPhase { idle, reading, matching, sending, done }

/// 页面进度条 / 统计用的进度快照。
class BatchCommandProgress {
  const BatchCommandProgress({
    required this.phase,
    required this.fraction,
    required this.message,
    this.imported = 0,
    this.found = 0,
    this.target = 0,
    this.sentOk = 0,
    this.sentFail = 0,
    this.pagesDone = 0,
    this.pagesTotal = 0,
    this.batchesDone = 0,
    this.batchesTotal = 0,
  });

  final BatchCommandPhase phase;

  /// 0~1，进度条进度。
  final double fraction;
  final String message;

  final int imported;
  final int found;
  final int target;
  final int sentOk;
  final int sentFail;
  final int pagesDone;
  final int pagesTotal;
  final int batchesDone;
  final int batchesTotal;
}

/// 一条下发记录：台账里查到的目标设备都会生成（含未下发/失败）。
class BatchCommandEntry {
  BatchCommandEntry({
    required this.sn,
    required this.tenantId,
    required this.deviceId,
    required this.deviceNo,
    required this.lastHeartbeatTime,
    required this.heartbeatAgeSeconds,
    required this.recordStatus,
    required this.commandLabel,
    this.rssi,
  });

  final String sn;
  final int tenantId;
  final int deviceId;
  final String deviceNo;

  /// 台账里的最近心跳时间原文（`yyyy-MM-dd HH:mm:ss`）。
  final String lastHeartbeatTime;

  /// 计算时的最近心跳年龄（秒）。
  final int heartbeatAgeSeconds;
  final int recordStatus;
  final String commandLabel;
  final int? rssi;

  /// 下发结果文案：待下发 / 已下发 / 下发失败 / 结果待核实 / 已取消（未下发）等。
  String result = '待下发';
  bool ok = false;
  bool attempted = false;
  String message = '';
  String platformName = '';
  DateTime? sentAt;
}

/// 一次整批指令下发的汇总结果。
class BatchCommandResult {
  const BatchCommandResult({
    required this.commandLabel,
    required this.imported,
    required this.found,
    required this.target,
    required this.sentOk,
    required this.sentFail,
    required this.entries,
    required this.canceled,
    required this.elapsed,
  });

  /// 本次下发的指令名称（用于汇总展示）。
  final String commandLabel;

  /// 去重后的 SM 码数。
  final int imported;

  /// 平台台账里查到的设备数。
  final int found;

  /// 本次实际下发对象数（开启「仅在线」时 = 在线设备数）。
  final int target;

  /// 下发成功（平台受理 / 回执成功）的台数。
  final int sentOk;

  /// 下发失败或结果待核实的台数。
  final int sentFail;
  final List<BatchCommandEntry> entries;
  final bool canceled;
  final Duration elapsed;
}

/// 整批设备指令下发执行器。
///
/// 1 万台怎么压进 1 分钟：
///  1. **批量读**：按租户用 `/iot/my-device/page` 每页 200 条（平台上限）拉台账，
///     4 并发 + 每页 30ms 间隔，1 万台约 50 页；
///  2. **批量写**：标准指令走 `/iot/my-device/send-command` 的 `deviceIds` 数组，
///     实测单次 200~500 台都能受理，这里默认 **200 台/批**、**3 并发**、
///     每批间隔 30ms，1 万台只需约 50 次写请求；
///  3. 只对台账里查到的设备下发（默认跳过最近 5 分钟无心跳的离线设备），
///     不会为每台单独查心跳/台账/回执；
///  4. 部分失败时才查一次最近指令回执，按 SM 码把失败原因归属到具体设备。
///
/// 注意：批量模式不逐台等待设备 ACK（那会线性变慢），结果以平台受理
/// 与指令回执为准；需要逐台等设备应答请用「一台设备指令下发」。
class BatchCommandRunner {
  BatchCommandRunner({
    required this.api,
    required this.option,
    this.onlineOnly = true,
    this.onProgress,
    this.onEntries,
    this.onLog,
  });

  final ApiClient api;
  final BatchCommandOption option;

  /// true = 只对最近 [onlineWindowSeconds] 秒内有心跳的设备下发。
  final bool onlineOnly;
  final void Function(BatchCommandProgress progress)? onProgress;
  final void Function(List<BatchCommandEntry> entries)? onEntries;
  final void Function(String message)? onLog;

  /// 台账每页条数：平台校验每页最大 200。
  static const int ledgerPageSize = 200;

  /// 台账分页读取并发（与停止录音一致）。
  static const int readConcurrency = 4;

  /// 一次 POST 携带的 deviceIds 数量（实测 500 可用，200 更均衡）。
  static const int sendBatchSize = 200;

  /// 批量下发并发。
  static const int sendConcurrency = 3;

  /// 在线判定窗口：最近 5 分钟内有心跳（与 PCB / 老化 / 停止录音一致）。
  static const int onlineWindowSeconds = 300;

  bool _canceled = false;
  bool get canceled => _canceled;
  void cancel() {
    _canceled = true;
  }

  void _log(String message) {
    AppLogger.instance.info('整批指令（${option.label}）：$message');
    onLog?.call(message);
  }

  Future<BatchCommandResult> run(List<String> rawSns) async {
    final timer = Stopwatch()..start();
    final sns = <String>[];
    final seen = <String>{};
    for (final raw in rawSns) {
      final sn = raw.trim();
      if (sn.isNotEmpty && seen.add(sn)) sns.add(sn);
    }
    if (sns.isEmpty) {
      return BatchCommandResult(
        commandLabel: option.label,
        imported: 0,
        found: 0,
        target: 0,
        sentOk: 0,
        sentFail: 0,
        entries: const [],
        canceled: false,
        elapsed: timer.elapsed,
      );
    }
    final targetSet = sns.toSet();
    final found = <String, LedgerDeviceStatus>{};
    var pagesDone = 0;
    var pagesTotal = 0;

    void emitReading([String? custom]) {
      onProgress?.call(BatchCommandProgress(
        phase: BatchCommandPhase.reading,
        fraction: pagesTotal <= 0 ? 0 : 0.6 * (pagesDone / pagesTotal),
        message: custom ??
            '正在批量读取设备台账（$pagesDone/$pagesTotal 页，每页 $ledgerPageSize 台）…',
        imported: sns.length,
        found: found.length,
        pagesDone: pagesDone,
        pagesTotal: pagesTotal,
      ));
    }

    void collect(Iterable<LedgerDeviceStatus> rows) {
      for (final row in rows) {
        if (row.deviceId <= 0 || !targetSet.contains(row.sn)) continue;
        final old = found[row.sn];
        if (old == null || row.lastHeartbeatMs > old.lastHeartbeatMs) {
          found[row.sn] = row;
        }
      }
    }

    // 1. 租户列表（设备台账按租户隔离）。
    var tenantIds = <int>[];
    try {
      tenantIds = await api.listTenantIds();
    } catch (e) {
      _log('读取租户列表失败，改用首台设备所属租户：$e');
    }
    if (tenantIds.isEmpty) {
      try {
        final first = await api.queryDevice(sns.first);
        tenantIds = [first.tenantId];
      } catch (_) {
        tenantIds = [1];
      }
    }

    // 2. 各租户先读第 1 页拿 total，算总页数用于进度条。
    final firstPages = <int, LedgerDeviceStatusPage>{};
    for (final tenantId in tenantIds) {
      try {
        final page = await api.fetchLedgerPage(
          tenantId: tenantId,
          pageNo: 1,
          pageSize: ledgerPageSize,
        );
        firstPages[tenantId] = page;
        collect(page.rows);
        pagesTotal += math.max(
          1,
          (page.total + ledgerPageSize - 1) ~/ ledgerPageSize,
        );
      } catch (e) {
        pagesTotal += 1;
        _log('租户 $tenantId 设备台账第 1 页读取失败：$e');
      }
      pagesDone++;
      emitReading('正在读取设备台账：租户 $tenantId（已读 $pagesDone/$pagesTotal 页）…');
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    if (firstPages.isEmpty) {
      throw const ApiException('读取设备台账失败：所有租户都请求失败，请检查网络或平台登录状态');
    }

    // 3. 剩余页 4 并发读取。
    final extra = <MapEntry<int, int>>[];
    for (final entry in firstPages.entries) {
      final totalPages = math.max(
        1,
        (entry.value.total + ledgerPageSize - 1) ~/ ledgerPageSize,
      );
      for (var pageNo = 2; pageNo <= totalPages; pageNo++) {
        extra.add(MapEntry(entry.key, pageNo));
      }
    }
    if (extra.isNotEmpty && !_canceled) {
      var next = 0;
      Future<void> worker() async {
        while (true) {
          if (_canceled) return;
          final index = next++;
          if (index >= extra.length) return;
          final task = extra[index];
          try {
            final page = await api.fetchLedgerPage(
              tenantId: task.key,
              pageNo: task.value,
              pageSize: ledgerPageSize,
            );
            collect(page.rows);
          } catch (e) {
            _log('租户 ${task.key} 台账第 ${task.value} 页读取失败：$e');
          }
          pagesDone++;
          emitReading();
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      }

      final workerCount = math.min(readConcurrency, extra.length);
      await Future.wait(List.generate(workerCount, (_) => worker()));
    }

    // 4. 核对目标设备：台账查到 +（可选）最近 5 分钟内有心跳。
    onProgress?.call(BatchCommandProgress(
      phase: BatchCommandPhase.matching,
      fraction: 0.6,
      message: '核对 ${sns.length} 个 SM 码的设备状态…',
      imported: sns.length,
      found: found.length,
      pagesDone: pagesDone,
      pagesTotal: pagesTotal,
    ));

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var foundCount = 0;
    final entries = <BatchCommandEntry>[];
    for (final sn in sns) {
      final row = found[sn];
      if (row == null) continue;
      foundCount++;
      final ageSec = row.lastHeartbeatMs <= 0
          ? -1
          : math.max(0, (nowMs - row.lastHeartbeatMs) ~/ 1000);
      final online = ageSec >= 0 && ageSec <= onlineWindowSeconds;
      if (onlineOnly && !online) continue;
      entries.add(BatchCommandEntry(
        sn: sn,
        tenantId: row.tenantId > 0 ? row.tenantId : 1,
        deviceId: row.deviceId,
        deviceNo: row.deviceNo,
        lastHeartbeatTime: row.lastHeartbeatTime,
        heartbeatAgeSeconds: ageSec,
        recordStatus: row.recordStatus,
        commandLabel: option.label,
        rssi: row.rssi,
      ));
    }
    final targetCount = entries.length;
    onEntries?.call(List<BatchCommandEntry>.of(entries));

    // 5. 按租户分组、每批 sendBatchSize 台批量下发。
    final groups = <int, List<BatchCommandEntry>>{};
    for (final entry in entries) {
      groups.putIfAbsent(entry.tenantId, () => []).add(entry);
    }
    final chunks = <_CommandChunk>[];
    for (final group in groups.entries) {
      final list = group.value;
      for (var i = 0; i < list.length; i += sendBatchSize) {
        final end = math.min(i + sendBatchSize, list.length);
        chunks.add(_CommandChunk(
          tenantId: group.key,
          entries: list.sublist(i, end),
        ));
      }
    }

    final totalBatches = chunks.length;
    var batchesDone = 0;
    var sentOk = 0;
    var sentFail = 0;

    void recount() {
      sentOk = 0;
      sentFail = 0;
      for (final entry in entries) {
        if (!entry.attempted) continue;
        if (entry.ok) {
          sentOk++;
        } else {
          sentFail++;
        }
      }
    }

    void emitSending([String? custom]) {
      onProgress?.call(BatchCommandProgress(
        phase: BatchCommandPhase.sending,
        fraction: totalBatches <= 0
            ? 0.6
            : 0.6 + 0.4 * (batchesDone / totalBatches),
        message: custom ??
            '正在批量下发「${option.label}」（$batchesDone/$totalBatches 批，每批最多 $sendBatchSize 台）…',
        imported: sns.length,
        found: foundCount,
        target: targetCount,
        sentOk: sentOk,
        sentFail: sentFail,
        pagesDone: pagesDone,
        pagesTotal: pagesTotal,
        batchesDone: batchesDone,
        batchesTotal: totalBatches,
      ));
    }

    if (chunks.isNotEmpty && !_canceled) {
      emitSending();
      var cursor = 0;
      Future<void> sendWorker() async {
        while (true) {
          if (_canceled) return;
          final index = cursor++;
          if (index >= chunks.length) return;
          final chunk = chunks[index];
          final startMs = DateTime.now().millisecondsSinceEpoch;
          final ids = chunk.entries.map((e) => e.deviceId).toList();
          final sentAt = DateTime.now();
          try {
            final outcome = await api.sendStandardCommandBatch(
              deviceIds: ids,
              command: option.command,
              params: option.params,
              tenantId: chunk.tenantId,
            );
            for (final entry in chunk.entries) {
              entry.attempted = true;
              entry.sentAt = sentAt;
              entry.platformName = outcome.platformName;
            }
            if (outcome.failed == 0) {
              for (final entry in chunk.entries) {
                entry.ok = true;
                entry.result = '已下发';
                entry.message = '平台受理成功';
              }
            } else {
              // 部分/全部失败：查最近回执，按 SM 码把失败原因归属到具体设备。
              try {
                final rows = await api.queryRecentCommands(
                  tenantId: chunk.tenantId,
                );
                _applyRecentCommands(chunk, rows, startMs);
              } catch (e) {
                _log('读取回执定位失败设备失败：$e');
              }
              final tail = '平台返回：成功 ${outcome.success} / 失败 ${outcome.failed}';
              for (final entry in chunk.entries) {
                if (entry.result != '待下发') continue;
                entry.ok = false;
                entry.result = outcome.success <= 0 ? '下发失败' : '结果待核实';
                entry.message = outcome.success <= 0
                    ? tail
                    : '$tail（未取到本台回执）';
              }
            }
          } catch (e) {
            for (final entry in chunk.entries) {
              entry.attempted = true;
              entry.sentAt = sentAt;
              entry.ok = false;
              entry.result = '下发失败';
              entry.message = '$e';
            }
            _log('批量「${option.label}」（租户 ${chunk.tenantId}，${ids.length} 台）请求失败：$e');
          }
          batchesDone++;
          recount();
          emitSending();
          onEntries?.call(List<BatchCommandEntry>.of(entries));
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      }

      final workers = math.min(sendConcurrency, chunks.length);
      await Future.wait(List.generate(workers, (_) => sendWorker()));
    }

    if (_canceled) {
      for (final entry in entries) {
        if (!entry.attempted) {
          entry.result = '已取消（未下发）';
          entry.message = '任务已手动停止';
        }
      }
    }
    if (entries.isNotEmpty) {
      recount();
      onEntries?.call(List<BatchCommandEntry>.of(entries));
    }

    final elapsed = timer.elapsed;
    final summary = '完成：导入 ${sns.length} 个 SM 码，平台查到 $foundCount 台，'
        '目标 $targetCount 台；'
        '已下发「${option.label}」$sentOk 台'
        '${sentFail > 0 ? '，失败/待核实 $sentFail 台' : ''}；'
        '耗时 ${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} 秒'
        '${_canceled ? '（任务已手动停止）' : ''}';
    onProgress?.call(BatchCommandProgress(
      phase: BatchCommandPhase.done,
      fraction: 1,
      message: summary,
      imported: sns.length,
      found: foundCount,
      target: targetCount,
      sentOk: sentOk,
      sentFail: sentFail,
      pagesDone: pagesDone,
      pagesTotal: pagesTotal,
      batchesDone: batchesDone,
      batchesTotal: totalBatches,
    ));
    _log(summary);
    return BatchCommandResult(
      commandLabel: option.label,
      imported: sns.length,
      found: foundCount,
      target: targetCount,
      sentOk: sentOk,
      sentFail: sentFail,
      entries: entries,
      canceled: _canceled,
      elapsed: elapsed,
    );
  }

  /// 用最近指令回执给本批每一台归属结果。
  void _applyRecentCommands(
    _CommandChunk chunk,
    List<Map<String, dynamic>> rows,
    int startMs,
  ) {
    final bySn = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      if (row[PlatformField.command]?.toString() != option.command) continue;
      final createTime = PlatformReader.asIntOr(row[PlatformField.createTime], 0);
      // 服务端 createTime 精确到秒，留 5 秒容差。
      if (createTime < startMs - 5000) continue;
      final sn = row[PlatformField.sn]?.toString() ?? '';
      if (sn.isEmpty) continue;
      final old = bySn[sn];
      if (old == null ||
          PlatformReader.asIntOr(row[PlatformField.id], 0) >
              PlatformReader.asIntOr(old[PlatformField.id], 0)) {
        bySn[sn] = row;
      }
    }
    for (final entry in chunk.entries) {
      final row = bySn[entry.sn];
      if (row == null) continue;
      final ack = CommandAck.fromJson(row);
      if (ack.failed) {
        entry.ok = false;
        entry.result = '下发失败';
        final reason = ack.failReason?.trim() ?? '';
        entry.message = reason.isEmpty ? '平台返回失败' : reason;
      } else if (ack.success) {
        entry.ok = true;
        entry.result = '已下发';
        entry.message = '回执成功';
      } else {
        entry.ok = true;
        entry.result = '已下发（等待回执）';
        entry.message = '平台已受理';
      }
    }
  }
}

class _CommandChunk {
  const _CommandChunk({required this.tenantId, required this.entries});

  final int tenantId;
  final List<BatchCommandEntry> entries;
}

/// 下发记录导出 CSV 的列定义（与界面表格列一致）。
class BatchCommandCsv {
  const BatchCommandCsv._();

  static List<List<dynamic>> rows(List<BatchCommandEntry> entries) => [
        [
          '序号',
          'SM码',
          '设备编号',
          '租户',
          'deviceId',
          '最近心跳时间',
          '心跳距今(秒)',
          '录音状态',
          '下发指令',
          '下发结果',
          '备注',
          '下发时间',
          '平台',
        ],
        for (var i = 0; i < entries.length; i++) _row(i, entries[i]),
      ];

  static List<dynamic> _row(int index, BatchCommandEntry entry) => [
        '${index + 1}',
        entry.sn,
        entry.deviceNo,
        '${entry.tenantId}',
        '${entry.deviceId}',
        entry.lastHeartbeatTime,
        '${entry.heartbeatAgeSeconds}',
        entry.recordStatus == RecordStatus.recording
            ? '录音中'
            : '未录音(${entry.recordStatus})',
        entry.commandLabel,
        entry.result,
        entry.message,
        _ts(entry.sentAt),
        entry.platformName,
      ];

  static String _ts(DateTime? t) {
    if (t == null) return '';
    String p(int v, [int n = 2]) => v.toString().padLeft(n, '0');
    return '${t.year}-${p(t.month)}-${p(t.day)} '
        '${p(t.hour)}:${p(t.minute)}:${p(t.second)}';
  }
}

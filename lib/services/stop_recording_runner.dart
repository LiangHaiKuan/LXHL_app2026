import 'dart:async';
import 'dart:math' as math;

import '../core/logger.dart';
import '../data/api_client.dart';
import '../data/models.dart';

/// 批量停止录音所处的阶段。
enum StopRecordingPhase { idle, reading, matching, sending, done }

/// 页面进度条 / 统计用的进度快照。
class StopRecordingProgress {
  const StopRecordingProgress({
    required this.phase,
    required this.fraction,
    required this.message,
    this.imported = 0,
    this.found = 0,
    this.online = 0,
    this.recording = 0,
    this.sentOk = 0,
    this.sentFail = 0,
    this.pagesDone = 0,
    this.pagesTotal = 0,
    this.batchesDone = 0,
    this.batchesTotal = 0,
  });

  final StopRecordingPhase phase;

  /// 0~1，进度条进度。
  final double fraction;
  final String message;

  final int imported;
  final int found;
  final int online;
  final int recording;
  final int sentOk;
  final int sentFail;
  final int pagesDone;
  final int pagesTotal;
  final int batchesDone;
  final int batchesTotal;
}

/// 一条操作记录：只有「在线且正在录音」的设备才会生成。
class StopRecordingEntry {
  StopRecordingEntry({
    required this.sn,
    required this.tenantId,
    required this.deviceId,
    required this.deviceNo,
    required this.lastHeartbeatTime,
    required this.heartbeatAgeSeconds,
    required this.recordStatus,
    required this.recordMode,
    this.rssi,
  });

  final String sn;
  final int tenantId;
  final int deviceId;
  final String deviceNo;

  /// 台账里的最近心跳时间原文（`yyyy-MM-dd HH:mm:ss`）。
  final String lastHeartbeatTime;

  /// 判定在线时的心跳年龄（秒）。
  final int heartbeatAgeSeconds;
  final int recordStatus;
  final int recordMode;
  final int? rssi;

  /// 下发结果文案：待下发 / 已下发结束录音 / 下发失败 / 已取消（未下发）等。
  String result = '待下发';

  /// true = 平台受理成功（含等待回执）；false = 失败/未下发。
  bool ok = false;

  /// 是否真的下发过（区分「没下发」与「下发失败」）。
  bool attempted = false;
  String message = '';
  String platformName = '';
  DateTime? sentAt;
}

/// 一次批量停止录音的汇总结果。
class StopRecordingResult {
  const StopRecordingResult({
    required this.imported,
    required this.found,
    required this.online,
    required this.recording,
    required this.sentOk,
    required this.sentFail,
    required this.entries,
    required this.canceled,
    required this.elapsed,
  });

  /// 去重后的 SM 码数。
  final int imported;

  /// 平台台账里查到的设备数。
  final int found;

  /// 在线（最近 5 分钟内有心跳）设备数。
  final int online;

  /// 在线且正在录音的设备数（即本次操作对象数）。
  final int recording;

  /// 下发成功 / 等待回执的台数。
  final int sentOk;

  /// 下发失败或结果待核实的台数。
  final int sentFail;
  final List<StopRecordingEntry> entries;
  final bool canceled;
  final Duration elapsed;
}

/// 批量停止录音执行器。
///
/// 为什么能 2 分钟内处理上万台、且不给后端造成压力：
///  1. **批量读**：按租户用 `/iot/my-device/page` 每页 200 条（平台上限）拉全量台账，
///     一次拿齐在线状态/心跳时间/录音状态（lastStatusJson.recordStatus），
///     而不是每台查一次心跳 + 台账；
///  2. **批量写**：结束录音走 `/iot/my-device/send-command`，`deviceIds` 一次带一批
///     （默认 50 台/请求），由平台逐台下发；
///  3. **有限并发 + 小间隔**：读 4 并发、写 2 并发，每次请求之间留 30~40ms，
///     1 万台约 50 页读 + 200 批写，共约 250 次请求即可完成（而不是 2 万+ 次）。
///
/// 判定口径（与 PCB 测试 / 老化验收一致）：
///  - 在线：最近 [onlineWindowSeconds] 秒（默认 300 秒）内有心跳；
///  - 正在录音：台账 `lastStatusJson.recordStatus == 1`；
///  - 只记录「在线且正在录音」的设备（不在线、没在录音的不进记录表）。
class StopRecordingRunner {
  StopRecordingRunner({
    required this.api,
    this.onProgress,
    this.onEntries,
    this.onLog,
  });

  final ApiClient api;
  final void Function(StopRecordingProgress progress)? onProgress;
  final void Function(List<StopRecordingEntry> entries)? onEntries;
  final void Function(String message)? onLog;

  /// 台账每页条数：平台校验每页最大 200。
  static const int ledgerPageSize = 200;

  /// 台账分页读取并发（适度并发，避免把网关打满）。
  static const int readConcurrency = 4;

  /// 一次 POST 携带的 deviceIds 数量（平台支持一次传多台）。
  static const int sendBatchSize = 50;

  /// 批量下发并发。
  static const int sendConcurrency = 2;

  /// 在线判定窗口：最近 5 分钟内有心跳（与 PCB 测试 / 老化验收一致）。
  static const int onlineWindowSeconds = 300;

  bool _canceled = false;
  bool get canceled => _canceled;
  void cancel() {
    _canceled = true;
  }

  void _log(String message) {
    AppLogger.instance.info('停止录音批量：$message');
    onLog?.call(message);
  }

  Future<StopRecordingResult> run(List<String> rawSns) async {
    final timer = Stopwatch()..start();
    final sns = <String>[];
    final seen = <String>{};
    for (final raw in rawSns) {
      final sn = raw.trim();
      if (sn.isNotEmpty && seen.add(sn)) sns.add(sn);
    }
    if (sns.isEmpty) {
      return StopRecordingResult(
        imported: 0,
        found: 0,
        online: 0,
        recording: 0,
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
      onProgress?.call(StopRecordingProgress(
        phase: StopRecordingPhase.reading,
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

    // 1. 有哪些租户（设备台账按租户隔离）。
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

    // 2. 先各租户读第 1 页，拿到 total 计算总页数（进度可量化）。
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

    // 3. 其余页有限并发读取（每页 200 条，1 万台约 50 页）。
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
          // 留一点间隔，避免瞬间高频请求网关。
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      }

      final workerCount = math.min(readConcurrency, extra.length);
      await Future.wait(List.generate(workerCount, (_) => worker()));
    }

    // 4. 逐台核对：在线 = 最近 5 分钟内有心跳；在录音 = recordStatus == 1。
    onProgress?.call(StopRecordingProgress(
      phase: StopRecordingPhase.matching,
      fraction: 0.6,
      message: '核对 ${sns.length} 个 SM 码的在线与录音状态…',
      imported: sns.length,
      found: found.length,
      pagesDone: pagesDone,
      pagesTotal: pagesTotal,
    ));

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var foundCount = 0;
    var onlineCount = 0;
    var recordingCount = 0;
    final entries = <StopRecordingEntry>[];
    for (final sn in sns) {
      final row = found[sn];
      if (row == null) continue;
      foundCount++;
      final ageSec = row.lastHeartbeatMs <= 0
          ? -1
          : math.max(0, (nowMs - row.lastHeartbeatMs) ~/ 1000);
      final online = ageSec >= 0 && ageSec <= onlineWindowSeconds;
      if (!online) continue;
      onlineCount++;
      if (row.recordStatus != RecordStatus.recording) continue;
      recordingCount++;
      entries.add(StopRecordingEntry(
        sn: sn,
        tenantId: row.tenantId > 0 ? row.tenantId : 1,
        deviceId: row.deviceId,
        deviceNo: row.deviceNo,
        lastHeartbeatTime: row.lastHeartbeatTime,
        heartbeatAgeSeconds: ageSec,
        recordStatus: row.recordStatus,
        recordMode: row.recordMode,
        rssi: row.rssi,
      ));
    }
    onEntries?.call(List<StopRecordingEntry>.of(entries));

    // 5. 只对「在线且正在录音」的设备批量下发「结束录音」。
    final groups = <int, List<StopRecordingEntry>>{};
    for (final entry in entries) {
      groups.putIfAbsent(entry.tenantId, () => []).add(entry);
    }
    final chunks = <_StopChunk>[];
    for (final group in groups.entries) {
      final list = group.value;
      for (var i = 0; i < list.length; i += sendBatchSize) {
        final end = math.min(i + sendBatchSize, list.length);
        chunks.add(_StopChunk(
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
      onProgress?.call(StopRecordingProgress(
        phase: StopRecordingPhase.sending,
        fraction: totalBatches <= 0
            ? 0.6
            : 0.6 + 0.4 * (batchesDone / totalBatches),
        message: custom ??
            '正在批量下发「结束录音」（$batchesDone/$totalBatches 批，每批最多 $sendBatchSize 台）…',
        imported: sns.length,
        found: foundCount,
        online: onlineCount,
        recording: recordingCount,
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
            final outcome = await api.sendStopRecordingBatch(
              deviceIds: ids,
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
                entry.result = '已下发结束录音';
                entry.message = '平台受理成功';
              }
            } else {
              // 部分/全部失败：查最近回执，按 SM 码把单台失败原因落下来。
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
            _log('批量结束录音（租户 ${chunk.tenantId}，${ids.length} 台）请求失败：$e');
          }
          batchesDone++;
          recount();
          emitSending();
          onEntries?.call(List<StopRecordingEntry>.of(entries));
          await Future<void>.delayed(const Duration(milliseconds: 40));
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
      onEntries?.call(List<StopRecordingEntry>.of(entries));
    }

    final elapsed = timer.elapsed;
    final summary = '完成：导入 ${sns.length} 个 SM 码，平台查到 $foundCount 台，在线 $onlineCount 台，'
        '其中正在录音 $recordingCount 台；'
        '已下发结束录音 $sentOk 台'
        '${sentFail > 0 ? '，失败/待核实 $sentFail 台' : ''}；'
        '耗时 ${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} 秒'
        '${_canceled ? '（任务已手动停止）' : ''}';
    onProgress?.call(StopRecordingProgress(
      phase: StopRecordingPhase.done,
      fraction: 1,
      message: summary,
      imported: sns.length,
      found: foundCount,
      online: onlineCount,
      recording: recordingCount,
      sentOk: sentOk,
      sentFail: sentFail,
      pagesDone: pagesDone,
      pagesTotal: pagesTotal,
      batchesDone: batchesDone,
      batchesTotal: totalBatches,
    ));
    _log(summary);
    return StopRecordingResult(
      imported: sns.length,
      found: foundCount,
      online: onlineCount,
      recording: recordingCount,
      sentOk: sentOk,
      sentFail: sentFail,
      entries: entries,
      canceled: _canceled,
      elapsed: elapsed,
    );
  }

  /// 用最近指令回执给本批每一台归属结果。返回是否至少匹配到一条回执。
  bool _applyRecentCommands(
    _StopChunk chunk,
    List<Map<String, dynamic>> rows,
    int startMs,
  ) {
    final bySn = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      if (row[PlatformField.command]?.toString() != '结束录音') continue;
      final createTime = PlatformReader.asIntOr(row[PlatformField.createTime], 0);
      // 服务端 createTime 精确到秒，留 5 秒容差（避免手机/服务器时钟差）。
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
    var matched = false;
    for (final entry in chunk.entries) {
      final row = bySn[entry.sn];
      if (row == null) continue;
      matched = true;
      final ack = CommandAck.fromJson(row);
      if (ack.failed) {
        entry.ok = false;
        entry.result = '下发失败';
        final reason = ack.failReason?.trim() ?? '';
        entry.message = reason.isEmpty ? '平台返回失败' : reason;
      } else if (ack.success) {
        entry.ok = true;
        entry.result = '已下发结束录音';
        entry.message = '回执成功';
      } else {
        entry.ok = true;
        entry.result = '已下发（等待回执）';
        entry.message = '平台已受理';
      }
    }
    return matched;
  }
}

class _StopChunk {
  const _StopChunk({required this.tenantId, required this.entries});

  final int tenantId;
  final List<StopRecordingEntry> entries;
}

/// 操作记录导出 CSV 的列定义（与界面表格列一致）。
class StopRecordingCsv {
  const StopRecordingCsv._();

  static List<List<dynamic>> rows(List<StopRecordingEntry> entries) => [
        [
          '序号',
          'SM码',
          '设备编号',
          '租户',
          'deviceId',
          '最近心跳时间',
          '心跳距今(秒)',
          '录音状态',
          '操作',
          '下发结果',
          '备注',
          '下发时间',
          '平台',
        ],
        for (var i = 0; i < entries.length; i++) _row(i, entries[i]),
      ];

  static List<dynamic> _row(int index, StopRecordingEntry entry) => [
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
        '结束录音',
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

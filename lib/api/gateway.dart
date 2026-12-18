/// 【接口层 · 第 5 层】门面（Facade）—— **业务代码唯一该 import 的 API 入口**。
///
/// 它把 `endpoints`（地址）/ `fields`（字段名）/ `parsing`（解释）/ `transport`
/// （传输）组合成有业务含义的方法：`queryDevice` / `queryRecordings` /
/// `sendStandardCommand` / `waitCommandAck` / `downloadAudio` …
///
/// 平台换接口时，判断"改哪一层"：
///  - 换域名/路径/分页参数名/MQTT topic  → `endpoints.dart`
///  - 换 JSON 字段名/数值语义              → `fields.dart`
///  - 换报文结构/嵌套层数                  → `parsing.dart`
///  - 换登录方式/token/错误码约定          → `transport.dart`
///  - 换"业务规则的调用方式"（很少发生）    → 本文件
///
/// 目录约定见 `lib/api/README.md`。
library;

import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/logger.dart';
import '../core/platform_config.dart';
import '../data/models.dart';
import 'endpoints.dart';
import 'fields.dart';
import 'parsing.dart';
import 'transport.dart';

/// 一次指令下发的完整结果。
///
/// "下发成功"不等于"设备应答成功"：平台会在下发阶段直接拒收
/// 不在此环境的设备（`failed=1`），这类拒收是零副作用的（设备压根没收到），
/// 所以可以安全地换另一个平台重发。
class DispatchOutcome {
  const DispatchOutcome({
    required this.data,
    required this.platformIndex,
    required this.platformName,
    required this.rejected,
    required this.tried,
    this.platformId = '',
    this.rejectReason,
    this.offline = false,
  });

  /// 平台返回的原始 data（含 success/failed 计数）。
  final Map<String, dynamic> data;

  final int platformIndex;
  final String platformName;
  final String platformId;

  /// true 表示所有平台都拒收（设备不在任何已配置的环境里）。
  final bool rejected;

  /// 依次尝试过的平台显示名，用于日志与报错。
  final List<String> tried;

  /// 平台写入回执表的原文原因（如"当前设备不在线，不能下发指令"）。
  final String? rejectReason;

  /// 平台明确告知设备整体离线（不是"在别的环境"）。此时换平台重试没有意义。
  final bool offline;

  Map<String, dynamic> get raw => data;
}

/// 批量标准指令下发接口返回的统计（平台 data 里的 success / failed）。
class CommandBatchOutcome {
  const CommandBatchOutcome({
    required this.success,
    required this.failed,
    required this.command,
    required this.platformName,
    required this.platformId,
  });

  final int success;
  final int failed;
  final String command;
  final String platformName;
  final String platformId;

  int get total => success + failed;
}

/// 平台 API 门面。
class ApiClient {
  ApiClient({List<PlatformConfig>? platforms})
      : _sessions = _buildSessions(platforms);

  static List<PlatformSession> _buildSessions(List<PlatformConfig>? platforms) {
    var list = platforms ?? PlatformStore.instance.platforms;
    if (list.isEmpty) list = PlatformStore.defaults();
    final usable =
        list.where((p) => p.enabled && p.baseUrl.trim().isNotEmpty).toList();
    return (usable.isEmpty ? PlatformStore.defaults() : usable)
        .map((p) => PlatformSession(p))
        .toList();
  }

  final List<PlatformSession> _sessions;

  /// 主平台索引：查询类请求优先走这里。平台之间共用数据库，
  /// 所以心跳、录音、回执等读取用哪套入口结果相同。
  int _primaryIndex = 0;

  /// SM 码 -> 平台 id。由标准指令的下发结果自动学习，
  /// 记住后同一批下发不必再逐个平台试。
  static const _snMapKey = 'c3_sn_platform_map_v1';
  final Map<String, String> _snPlatform = {};
  bool _snMapLoaded = false;

  /// 台账缓存（按租户）。新增设备后最多 3 分钟内可能查不到，重试一次即可。
  final Map<String, List<Map<String, dynamic>>> _ledgerCache = {};
  final Map<String, DateTime> _ledgerCacheAt = {};

  List<PlatformConfig> get platforms => _sessions.map((s) => s.cfg).toList();

  int get platformCount => _sessions.length;

  String platformNameAt(int index) => _sessions[index].cfg.displayName;

  int _indexOfId(String id) {
    for (var i = 0; i < _sessions.length; i++) {
      if (_sessions[i].cfg.id == id) return i;
    }
    return -1;
  }

  /// 本机偏好存储（只用来记「SM 码属于哪个平台」）。
  Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

  Future<void> _loadSnMap() async {
    if (_snMapLoaded) return;
    _snMapLoaded = true;
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(_snMapKey);
      if (raw == null || raw.isEmpty) return;
      final value = jsonDecode(raw);
      if (value is Map) {
        value.forEach((k, v) => _snPlatform['$k'] = '$v');
      }
      AppLogger.instance.info('已加载 ${_snPlatform.length} 条 SM→平台 记忆');
    } catch (e) {
      AppLogger.instance.error('读取 SM→平台 记忆失败：$e');
    }
  }

  Future<void> _rememberPlatform(String sn, String platformId) async {
    await _loadSnMap();
    if (_snPlatform[sn] == platformId) return;
    _snPlatform[sn] = platformId;
    try {
      final prefs = await _prefs();
      await prefs.setString(_snMapKey, jsonEncode(_snPlatform));
    } catch (_) {}
  }

  /// 已知该 SM 码属于哪个平台时返回平台显示名，否则 null。
  String? rememberedPlatformName(String sn) {
    final id = _snPlatform[sn];
    if (id == null) return null;
    final idx = _indexOfId(id);
    return idx >= 0 ? _sessions[idx].cfg.displayName : null;
  }

  // ---------------------------------------------------------------- 登录

  /// 登录所有平台，只要有一个成功就算成功（其余平台失败只在日志里提示）。
  Future<void> login() async {
    final errors = <String>[];
    var okCount = 0;
    for (final s in _sessions) {
      try {
        await s.ensureLogin();
        okCount++;
      } catch (e) {
        errors.add('${s.cfg.displayName}: $e');
      }
    }
    if (okCount == 0) {
      throw ApiException(
        _sessions.length == 1
            ? errors.first
            : '所有平台都登录失败：\n${errors.join('\n')}',
      );
    }
    await _loadSnMap();
    if (errors.isNotEmpty) {
      AppLogger.instance.error('部分平台不可用：${errors.join(' / ')}');
    }
    AppLogger.instance.info('平台就绪：$okCount/${_sessions.length}');
  }

  /// 重新登录（平台管理页改配置后调用）。
  Future<void> reloginAll() async {
    for (final s in _sessions) {
      s.token = null;
      s.expiry = null;
    }
    await login();
  }

  // ---------------------------------------------------------------- 底层路由

  /// 幂等读请求：主平台优先，失败自动换下一个平台。
  /// 各平台共用同一个数据库，所以查询类接口用哪套入口结果一致。
  Future<Map<String, dynamic>> _requestAny(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
    int? visitTenantId,
  }) async {
    final order = <int>[
      _primaryIndex,
      for (var i = 0; i < _sessions.length; i++)
        if (i != _primaryIndex) i,
    ];
    Object? lastError;
    for (final i in order) {
      if (!_sessions[i].usable) continue;
      try {
        final json = await _sessions[i].request(
          method,
          path,
          query: query,
          body: body,
          visitTenantId: visitTenantId,
        );
        _primaryIndex = i;
        return json;
      } catch (e) {
        lastError = e;
        AppLogger.instance.error('平台 ${_sessions[i].cfg.displayName} 请求失败：$e');
      }
    }
    throw lastError is ApiException
        ? lastError
        : ApiException('所有平台都不可用：$lastError');
  }

  /// 取分页结果里的 `data.list`。
  List<Map<String, dynamic>> _rows(Map<String, dynamic> json) =>
      PlatformReader.asRows(PlatformReader.asMap(json[PlatformField.data])[PlatformField.list]);

  // ---------------------------------------------------------------- 查询

  Future<DeviceInfo> queryDevice(String sn) async {
    Map<String, dynamic> latest = const {};
    Map<String, dynamic> raw = const {};
    var fullHeartbeatAtMs = 0;
    try {
      final json = await _requestAny(
        'GET',
        ApiPath.heartbeatPage,
        query: {ApiParam.pageNo: 1, ApiParam.pageSize: 30, PlatformField.sn: sn},
      );
      final rows = _rows(json);
      if (rows.isNotEmpty) {
        final snap = pickHeartbeat(rows);
        latest = Map<String, dynamic>.from(snap.latest);
        raw = snap.raw;
        fullHeartbeatAtMs = snap.fullAtMs;
      }
    } catch (e) {
      // 心跳表查不到不代表设备不存在（新装设备还没上报过），继续走台账。
      AppLogger.instance.error('心跳查询失败，改用设备台账：$e');
    }

    final tenantFromHeartbeat =
        PlatformReader.asInt(latest[PlatformField.tenantId]);
    Map<String, dynamic>? ledger;
    try {
      ledger = await queryDeviceLedger(sn, tenantId: tenantFromHeartbeat);
    } catch (e) {
      AppLogger.instance.error('设备台账查询失败：$e');
    }

    if (latest.isEmpty && ledger == null) {
      throw ApiException('没有查到 SM 码 $sn 的心跳或台账记录，请确认 SN 是否属于本平台');
    }

    final deviceId =
        PlatformReader.asInt(latest[PlatformField.deviceId]) ??
            PlatformReader.asInt(ledger?[PlatformField.id]) ??
            0;
    if (deviceId <= 0) {
      throw ApiException('SM 码 $sn 已找到台账，但缺少设备 ID，无法下发指令');
    }
    return DeviceInfo(
      sn: PlatformReader.asString(latest[PlatformField.sn], sn),
      deviceId: deviceId,
      deviceNo: PlatformReader.asString(
        latest[PlatformField.deviceNo],
        PlatformReader.asString(ledger?[PlatformField.deviceNo]),
      ),
      tenantId: tenantFromHeartbeat ??
          PlatformReader.asInt(ledger?[PlatformField.tenantId]) ??
          1,
      heartbeat: latest,
      rawPayload: raw,
      fullHeartbeatAtMs: fullHeartbeatAtMs,
      ledger: ledger ?? const {},
    );
  }

  /// 按租户 + 时间窗口读取心跳日志的一页（新→旧），供整批信号分析使用。
  ///
  /// `/iot/heartbeat-log/page` 支持 `beginTime` / `endTime`（`yyyy-MM-dd HH:mm:ss`），
  /// 且不带 `sn` 时返回该租户**全部设备**的心跳；每页最大 200 条。
  /// 这里只保留 `dataType=002` 且 `4g_rssi` 在 0~31 的样本，过滤 001 与哨兵值（如 99），
  /// 既省内存也避免把无效值算进均值。
  Future<HeartbeatLogPage> fetchHeartbeatWindowPage({
    required int tenantId,
    required String beginTime,
    required String endTime,
    required int pageNo,
    int pageSize = 200,
  }) async {
    final json = await _requestAny(
      'GET',
      ApiPath.heartbeatPage,
      query: {
        ApiParam.pageNo: pageNo,
        ApiParam.pageSize: pageSize,
        ApiParam.beginTime: beginTime,
        ApiParam.endTime: endTime,
      },
      visitTenantId: tenantId,
    );
    final data = PlatformReader.asMap(json[PlatformField.data]);
    final rows = PlatformReader.asRows(data[PlatformField.list]);
    final total = PlatformReader.asIntOr(data[PlatformField.total], 0);
    final samples = <HeartbeatSignalSample>[];
    for (final row in rows) {
      final sn = PlatformReader.asString(row[PlatformField.sn]);
      if (sn.isEmpty) continue;
      final payload = parseRawPayload(row[PlatformField.rawPayload]);
      if (payload[PlatformField.dataType]?.toString() != HeartbeatType.full) {
        continue;
      }
      final rssi = PlatformReader.asInt(payload[PlatformField.rssi]);
      if (rssi == null || rssi < 0 || rssi > 31) continue;
      final timeMs = PlatformReader.asIntOr(row[PlatformField.createTime], 0);
      if (timeMs <= 0) continue;
      samples.add(HeartbeatSignalSample(sn: sn, timeMs: timeMs, rssi: rssi));
    }
    return HeartbeatLogPage(samples: samples, total: total);
  }

  /// 查询设备最近 [hours] 小时所有 `dataType=002` 心跳的 4G 信号值，按时间升序。
  ///
  /// 单台查询按 `sn` 倒序拉取、客户端截到 `now - hours` 窗口内（2 小时约 1 页就够）。
  /// 注：心跳日志接口其实支持 `beginTime/endTime`（`yyyy-MM-dd HH:mm:ss`），
  /// 但早先用 `createTime` 等参数探测时 total 不变，误以为不支持；整批查询已改用
  /// `fetchHeartbeatWindowPage()` 带时间过滤 + 不传 sn 拉整租户。
  Future<List<RssiPoint>> queryRssiHistory({
    required String sn,
    int hours = 2,
  }) async {
    final cutoff = DateTime.now().millisecondsSinceEpoch - hours * 3600 * 1000;
    final points = <RssiPoint>[];
    final seen = <int>{};
    const pageSize = 100;
    for (var page = 1; page <= 10; page++) {
      final json = await _requestAny(
        'GET',
        ApiPath.heartbeatPage,
        query: {
          ApiParam.pageNo: page,
          ApiParam.pageSize: pageSize,
          PlatformField.sn: sn,
        },
      );
      final rows = _rows(json);
      if (rows.isEmpty) break;
      var oldest = 0;
      for (final row in rows) {
        final timeMs = PlatformReader.asIntOr(row[PlatformField.createTime], 0);
        if (oldest == 0 || timeMs < oldest) oldest = timeMs;
        if (timeMs < cutoff) continue;
        final id = PlatformReader.asIntOr(row[PlatformField.id], 0);
        if (id > 0 && !seen.add(id)) continue;
        final payload = parseRawPayload(row[PlatformField.rawPayload]);
        if (payload[PlatformField.dataType]?.toString() != HeartbeatType.full) {
          continue;
        }
        final rssi = PlatformReader.asInt(payload[PlatformField.rssi]);
        if (rssi == null) continue;
        points.add(RssiPoint(timeMs: timeMs, rssi: rssi, heartbeatId: id));
      }
      if (oldest < cutoff || rows.length < pageSize) break;
    }
    points.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    AppLogger.instance.info(
      '4G信号历史：$sn 近 $hours 小时取到 ${points.length} 条 002 心跳',
    );
    return points;
  }

  /// 查单台设备最近 [hours] 小时内 `dataType=002` 心跳历史，
  /// 找 **严格大于** [threshold] 的 `4g_rssi` 档位。
  ///
  /// - 按时间从新到旧翻页，一旦查到 `rssi > threshold` 立刻停止查询返回通过；
  /// - 没查到也翻完整个时间窗口，返回窗口内最高档位用于失败提示；
  /// - 只保留 0~31 的有效值（过滤 001 精简心跳与 99 等哨兵值）；
  /// - 服务端同时支持 `sn` + `beginTime/endTime`，这里再按本机时间窗口兜底过滤。
  Future<RssiDayPeakResult> queryRssiDayPeak({
    required String sn,
    required int threshold,
    int hours = 24,
  }) async {
    final now = DateTime.now();
    final cutoff = now.millisecondsSinceEpoch - hours * 3600 * 1000;
    final beginTime = _apiTime(now.subtract(Duration(hours: hours)));
    final endTime = _apiTime(now.add(const Duration(minutes: 1)));
    const pageSize = 200;
    const maxPages = 60;
    var validCount = 0;
    var pages = 0;
    int? maxRssi;

    for (var page = 1; page <= maxPages; page++) {
      final json = await _requestAny(
        'GET',
        ApiPath.heartbeatPage,
        query: {
          ApiParam.pageNo: page,
          ApiParam.pageSize: pageSize,
          PlatformField.sn: sn,
          ApiParam.beginTime: beginTime,
          ApiParam.endTime: endTime,
        },
      );
      pages = page;
      final rows = _rows(json);
      if (rows.isEmpty) break;
      var oldest = 0;
      for (final row in rows) {
        final timeMs = PlatformReader.asIntOr(row[PlatformField.createTime], 0);
        if (timeMs > 0 && (oldest == 0 || timeMs < oldest)) oldest = timeMs;
        if (timeMs < cutoff) continue;
        final rowSn = PlatformReader.asString(row[PlatformField.sn]);
        if (rowSn.isNotEmpty && rowSn != sn) continue;
        final payload = parseRawPayload(row[PlatformField.rawPayload]);
        if (payload[PlatformField.dataType]?.toString() != HeartbeatType.full) {
          continue;
        }
        final rssi = PlatformReader.asInt(payload[PlatformField.rssi]);
        if (rssi == null || rssi < 0 || rssi > 31) continue;
        validCount++;
        if (maxRssi == null || rssi > maxRssi) maxRssi = rssi;
        if (rssi > threshold) {
          AppLogger.instance.info(
            '4G信号历史：$sn 近 $hours 小时查到 $rssi/31 > $threshold，'
            '第 $page 页提前结束（共查 $validCount 条 002）',
          );
          return RssiDayPeakResult(
            passed: true,
            maxRssi: maxRssi,
            hitRssi: rssi,
            hitTimeMs: timeMs,
            validCount: validCount,
            pages: pages,
            stoppedEarly: true,
          );
        }
      }
      if (rows.length < pageSize) break;
      if (oldest > 0 && oldest < cutoff) break;
    }

    AppLogger.instance.info(
      '4G信号历史：$sn 近 $hours 小时未出现 >$threshold 的信号'
      '（最高 ${maxRssi ?? '-'}/31，共查 $validCount 条 002，$pages 页）',
    );
    return RssiDayPeakResult(
      passed: false,
      maxRssi: maxRssi,
      hitRssi: null,
      hitTimeMs: 0,
      validCount: validCount,
      pages: pages,
      stoppedEarly: false,
    );
  }

  static String _apiTime(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  /// 设备台账接口：`/iot/my-device/page`。
  ///
  /// 注意它**不支持 `sn` 过滤**（传了会返回 total=0），只支持 `deviceNo`。
  /// 所以这里按页扫描、按 sn 精确匹配；133 台设备 2 页就能扫完。
  /// 台账里没有的设备要么是 UUID 未注册，要么在别的租户。
  ///
  /// 批量测试时每台都翻两页太浪费，这里按租户缓存 3 分钟。
  Future<Map<String, dynamic>?> queryDeviceLedger(
    String sn, {
    int? tenantId,
  }) async {
    final key = '${tenantId ?? 'default'}';
    final fetchedAt = _ledgerCacheAt[key];
    final expired = fetchedAt == null ||
        DateTime.now().difference(fetchedAt) > const Duration(minutes: 3);
    if (expired || _ledgerCache[key] == null) {
      _ledgerCache[key] = await _fetchLedgerPage(tenantId);
      _ledgerCacheAt[key] = DateTime.now();
    }
    for (final row in _ledgerCache[key] ?? const <Map<String, dynamic>>[]) {
      if (row[PlatformField.sn]?.toString() == sn) return row;
    }
    return null;
  }

  /// 按租户拉全量台账（每页 100 条，最多 5 页）。
  Future<List<Map<String, dynamic>>> _fetchLedgerPage(int? tenantId) async {
    const pageSize = 100;
    final rows = <Map<String, dynamic>>[];
    for (var page = 1; page <= 5; page++) {
      final json = await _requestAny(
        'GET',
        ApiPath.deviceLedgerPage,
        query: {ApiParam.pageNo: page, ApiParam.pageSize: pageSize},
        visitTenantId: tenantId,
      );
      final data = json[PlatformField.data];
      if (data is! Map) break;
      final list = PlatformReader.asRows(data[PlatformField.list]);
      rows.addAll(list);
      final total = PlatformReader.asIntOr(data[PlatformField.total], 0);
      if (list.length < pageSize || page * pageSize >= total) break;
    }
    AppLogger.instance.info('设备台账已缓存 ${rows.length} 台（租户 ${tenantId ?? '-'}）');
    return rows;
  }

  /// 平台租户 id 列表。设备台账按租户隔离，批量读台账前先拿租户清单。
  Future<List<int>> listTenantIds() async {
    final json = await _requestAny('GET', ApiPath.tenantSimpleList);
    final raw = json[PlatformField.data];
    final out = <int>[];
    void addId(Object? value) {
      final id = PlatformReader.asInt(PlatformReader.asMap(value)[PlatformField.id]);
      if (id != null && id > 0 && !out.contains(id)) out.add(id);
    }

    if (raw is List) {
      for (final item in raw) {
        addId(item);
      }
    } else if (raw is Map) {
      for (final item in PlatformReader.asRows(raw[PlatformField.list])) {
        addId(item);
      }
    }
    return out;
  }

  /// 读取某租户设备台账的一页（平台每页上限 200 条）。
  ///
  /// 台账行带最新心跳时间与 `lastStatusJson`（含 recordStatus），
  /// 批量操作时按页读全量再按导入的 SM 码匹配，避免逐台发请求。
  Future<LedgerDeviceStatusPage> fetchLedgerPage({
    required int tenantId,
    required int pageNo,
    int pageSize = 200,
  }) async {
    final json = await _requestAny(
      'GET',
      ApiPath.deviceLedgerPage,
      query: {ApiParam.pageNo: pageNo, ApiParam.pageSize: pageSize},
      visitTenantId: tenantId,
    );
    final data = PlatformReader.asMap(json[PlatformField.data]);
    final rows = PlatformReader.asRows(data[PlatformField.list]);
    final total = PlatformReader.asIntOr(data[PlatformField.total], 0);
    return LedgerDeviceStatusPage(
      rows: rows.map((row) => _parseLedgerStatus(row, tenantId)).toList(),
      total: total,
    );
  }

  LedgerDeviceStatus _parseLedgerStatus(Map<String, dynamic> row, int tenantId) {
    var status = const <String, dynamic>{};
    final rawStatus = row[PlatformField.lastStatusJson];
    if (rawStatus is Map) {
      status = Map<String, dynamic>.from(rawStatus);
    } else if (rawStatus is String && rawStatus.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawStatus);
        if (decoded is Map) status = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    final hbText = row[PlatformField.lastHeartbeatTime]?.toString() ?? '';
    var hbMs = 0;
    if (hbText.trim().isNotEmpty) {
      final dt = DateTime.tryParse(hbText.trim().replaceFirst(' ', 'T'));
      hbMs = dt?.millisecondsSinceEpoch ?? 0;
    }
    final rowTenant = PlatformReader.asInt(row[PlatformField.tenantId]) ?? tenantId;
    return LedgerDeviceStatus(
      sn: PlatformReader.asString(row[PlatformField.sn]),
      deviceId: PlatformReader.asIntOr(row[PlatformField.id], 0),
      tenantId: rowTenant <= 0 ? tenantId : rowTenant,
      deviceNo: PlatformReader.asString(row[PlatformField.deviceNo]),
      lastHeartbeatTime: hbText,
      lastHeartbeatMs: hbMs,
      onlineStatus: PlatformReader.asIntOr(
        row[PlatformField.onlineStatus],
        OnlineStatus.offline,
      ),
      recordStatus: PlatformReader.asIntOr(
        status[PlatformField.recordStatus],
        RecordStatus.unknown,
      ),
      recordMode: PlatformReader.asIntOr(status[PlatformField.recordMode], -1),
      rssi: PlatformReader.asInt(status[PlatformField.rssi]),
    );
  }

  /// 批量下发标准指令：平台 `deviceIds` 支持一次传多台（实测 200~500 台/次
  /// 均可受理），返回 success / failed 计数并逐台写入指令回执。
  ///
  /// 下发类 POST 不自动重试/换平台，避免重复执行或扩大副作用；
  /// 传多台时由服务层分组、限量分批。
  Future<CommandBatchOutcome> sendStandardCommandBatch({
    required List<int> deviceIds,
    required String command,
    String params = '',
    required int tenantId,
  }) async {
    if (deviceIds.isEmpty) {
      return CommandBatchOutcome(
        success: 0,
        failed: 0,
        command: command,
        platformName: '',
        platformId: '',
      );
    }
    final order = <int>[
      _primaryIndex,
      for (var i = 0; i < _sessions.length; i++)
        if (i != _primaryIndex) i,
    ];
    Object? lastError;
    for (final idx in order) {
      final s = _sessions[idx];
      if (!s.usable) continue;
      try {
        final json = await s.request(
          'POST',
          ApiPath.sendCommand,
          body: {
            PlatformField.deviceIds: deviceIds,
            PlatformField.command: command,
            PlatformField.params: params,
          },
          visitTenantId: tenantId,
        );
        final data = PlatformReader.asMap(json[PlatformField.data]);
        final success = PlatformReader.asIntOr(data[PlatformField.success], 0);
        final failed = PlatformReader.asIntOr(data[PlatformField.failed], 0);
        AppLogger.instance.command(
          '批量指令 $command | ${deviceIds.length} 台 | 平台=${s.cfg.displayName} | '
          'success=$success failed=$failed',
        );
        return CommandBatchOutcome(
          success: success,
          failed: failed,
          command: command,
          platformName: s.cfg.displayName,
          platformId: s.cfg.id,
        );
      } catch (e) {
        lastError = e;
        AppLogger.instance.error('批量指令 $command 失败（${s.cfg.displayName}）：$e');
      }
    }
    throw lastError is ApiException
        ? lastError
        : ApiException('批量指令 $command 失败：$lastError');
  }

  /// 批量下发「结束录音」（兼容旧调用）。
  Future<CommandBatchOutcome> sendStopRecordingBatch({
    required List<int> deviceIds,
    required int tenantId,
  }) =>
      sendStandardCommandBatch(
        deviceIds: deviceIds,
        command: '结束录音',
        tenantId: tenantId,
      );

  /// 按租户读取最近指令回执（批量下发部分失败时用来定位哪几台失败及原因）。
  Future<List<Map<String, dynamic>>> queryRecentCommands({
    required int tenantId,
    int pageSize = 200,
  }) async {
    final json = await _requestAny(
      'GET',
      ApiPath.commandPage,
      query: {ApiParam.pageNo: 1, ApiParam.pageSize: pageSize},
      visitTenantId: tenantId,
    );
    return _rows(json);
  }

  Future<List<RecordingInfo>> queryRecordings(
    String sn, {
    required int tenantId,
    int pageSize = 30,
  }) async {
    final json = await _requestAny(
      'GET',
      ApiPath.recordingPage,
      query: {
        ApiParam.pageNo: 1,
        ApiParam.pageSize: pageSize,
        PlatformField.sn: sn,
        PlatformField.fileName: '',
      },
      visitTenantId: tenantId,
    );
    return _rows(json).map(RecordingInfo.fromJson).toList();
  }

  Future<int> latestRecordingId(String sn, int tenantId) async {
    final list = await queryRecordings(sn, tenantId: tenantId, pageSize: 1);
    return list.isEmpty ? 0 : list.first.id;
  }

  // ---------------------------------------------------------------- 下发

  /// 下发顺序：记忆过的平台 -> 主平台 -> 其余平台。
  List<int> _dispatchOrder(String? sn) {
    final order = <int>[];
    if (sn != null && sn.isNotEmpty) {
      final remembered = _snPlatform[sn];
      if (remembered != null) {
        final idx = _indexOfId(remembered);
        if (idx >= 0) order.add(idx);
      }
    }
    if (!order.contains(_primaryIndex)) order.add(_primaryIndex);
    for (var i = 0; i < _sessions.length; i++) {
      if (!order.contains(i) && _sessions[i].usable) order.add(i);
    }
    if (order.isEmpty) order.add(0);
    return order;
  }

  /// 1 个平台的在线设备数为 0 时平台会返回 failed=1 —— 这只是"没送出去"，
  /// 不代表设备坏了，换另一个平台重发即可（拒收是零副作用的）。
  static bool isDispatchRejected(Map<String, dynamic> data) {
    final failed = PlatformReader.asIntOr(data[PlatformField.failed], 0);
    final success = PlatformReader.asIntOr(data[PlatformField.success], 0);
    return failed > 0 && success == 0;
  }

  /// 下发标准指令，自动在所有已配置平台间切换。
  ///
  /// 为什么可以放心重发：平台对"设备不在本环境"的处理是**下发阶段直接拒收**，
  /// 消息根本没进 MQTT，设备收不到任何东西。所以依次尝试不会造成重复执行。
  Future<DispatchOutcome> sendStandardCommand({
    required int deviceId,
    required String command,
    String params = '',
    int? visitTenantId,
    String? sn,
    int baselineId = 0,
  }) async {
    final order = _dispatchOrder(sn);
    final tried = <String>[];
    var lastData = <String, dynamic>{};
    var lastIndex = order.first;
    String? lastReason;
    for (final idx in order) {
      final s = _sessions[idx];
      if (!s.usable) continue;
      tried.add(s.cfg.displayName);
      lastIndex = idx;
      try {
        final json = await s.request(
          'POST',
          ApiPath.sendCommand,
          body: {
            PlatformField.deviceIds: [deviceId],
            PlatformField.command: command,
            PlatformField.params: params,
          },
          visitTenantId: visitTenantId,
        );
        final data = PlatformReader.asMap(json[PlatformField.data]);
        lastData = data;
        if (!isDispatchRejected(data)) {
          AppLogger.instance.command(
            '$command | deviceId=$deviceId | 平台=${s.cfg.displayName} | '
            'success=${data[PlatformField.success]}',
          );
          if (sn != null && sn.isNotEmpty) {
            await _rememberPlatform(sn, s.cfg.id);
          }
          _primaryIndex = idx;
          return DispatchOutcome(
            data: data,
            platformIndex: idx,
            platformName: s.cfg.displayName,
            platformId: s.cfg.id,
            rejected: false,
            tried: tried,
          );
        }

        // 拒收：把平台写进回执表的原文原因读出来。这能区分两种完全不同的情况：
        //  a) "设备未连接当前环境的 MQTT 服务" -> 设备在别的平台，换下一个继续试；
        //  b) "当前设备不在线，不能下发指令"      -> 设备整体离线，换平台也没用，直接结束。
        // 拒收回执是【立即】写入的，所以这次多查一次几乎不增加耗时。
        String? reason;
        if (sn != null && sn.isNotEmpty) {
          reason = await _recentRejectReason(
            session: s,
            sn: sn,
            command: command,
            visitTenantId: visitTenantId,
            baselineId: baselineId,
          );
        }
        if (reason != null) lastReason = reason;
        AppLogger.instance.command(
          '平台 ${s.cfg.displayName} 拒收 $command'
          '（${reason ?? '设备可能不在此环境'}），换下一个平台',
        );
        if (reason != null && reason.contains('不在线')) {
          AppLogger.instance.error('设备整体离线，停止换平台：$command | $reason');
          return DispatchOutcome(
            data: data,
            platformIndex: idx,
            platformName: s.cfg.displayName,
            platformId: s.cfg.id,
            rejected: true,
            tried: tried,
            rejectReason: reason,
            offline: true,
          );
        }
      } catch (e) {
        AppLogger.instance.error('平台 ${s.cfg.displayName} 下发异常：$e');
      }
    }
    AppLogger.instance.error(
      '所有平台都拒收 $command | deviceId=$deviceId | 已试 ${tried.join(' / ')}',
    );
    return DispatchOutcome(
      data: lastData,
      platformIndex: lastIndex,
      platformName: _sessions[lastIndex].cfg.displayName,
      platformId: _sessions[lastIndex].cfg.id,
      rejected: true,
      tried: tried,
      rejectReason: lastReason,
    );
  }

  /// 读该设备最近一次（本次下发之后）同命令回执的失败原因。
  Future<String?> _recentRejectReason({
    required PlatformSession session,
    required String sn,
    required String command,
    int? visitTenantId,
    int baselineId = 0,
  }) async {
    try {
      final json = await session.request(
        'GET',
        ApiPath.commandPage,
        query: {ApiParam.pageNo: 1, ApiParam.pageSize: 5, PlatformField.sn: sn},
        visitTenantId: visitTenantId,
      );
      final cutoff = DateTime.now().millisecondsSinceEpoch - 30000;
      for (final row in _rows(json)) {
        if (row[PlatformField.sn]?.toString() != sn) continue;
        if (row[PlatformField.command]?.toString() != command) continue;
        final id = PlatformReader.asIntOr(row[PlatformField.id], 0);
        if (baselineId > 0 && id <= baselineId) continue;
        final ct = PlatformReader.asIntOr(row[PlatformField.createTime], 0);
        if (baselineId <= 0 && ct < cutoff) continue;
        final reason = row[PlatformField.failReason]?.toString() ?? '';
        return reason.isEmpty ? null : reason;
      }
    } catch (_) {}
    return null;
  }

  /// 下发自定义指令（自研 4G 协议的自定义报文）。
  ///
  /// 注意：这个接口的下发返回值**不能用来判断设备是否在环境里**
  /// （实测不在环境的设备也返回 success=1，它是异步投递）。因此：
  ///  - 已知该 SM 码属于哪个平台时，只发给那一个平台，避免设备收到重复消息；
  ///  - 未知时发给所有平台（心跳类指令本身无害，设备只会收到实际连通的那一条）。
  Future<DispatchOutcome> sendCustomCommand({
    required DeviceInfo device,
    required String dataType,
    Map<String, dynamic> paras = const {},
    String protocol = MqttProtocol.self4g,
  }) async {
    final targets = <int>[];
    final remembered = _snPlatform[device.sn];
    if (remembered != null) {
      final idx = _indexOfId(remembered);
      if (idx >= 0 && _sessions[idx].usable) targets.add(idx);
    }
    if (targets.isEmpty) {
      for (var i = 0; i < _sessions.length; i++) {
        if (_sessions[i].usable) targets.add(i);
      }
    }
    if (targets.isEmpty) targets.add(0);

    final tried = <String>[];
    var lastData = <String, dynamic>{};
    var lastIndex = targets.first;
    for (final idx in targets) {
      final s = _sessions[idx];
      tried.add(s.cfg.displayName);
      lastIndex = idx;
      final now = DateTime.now().millisecondsSinceEpoch.toString();
      final String topic;
      final Map<String, dynamic> payload;
      if (protocol == MqttProtocol.self4g) {
        final target = device.deviceNo.isNotEmpty ? device.deviceNo : device.sn;
        topic = MqttProtocol.topicSelf4g(target, now);
        payload = {
          'messageID': now,
          'messageId': now,
          'deviceID': target,
          'deviceSN': device.sn,
          'deviceType': '4G',
          PlatformField.dataType: dataType,
          'code': 1,
          PlatformField.paras: paras,
        };
      } else {
        topic = MqttProtocol.topicLegacy(device.deviceNo);
        payload = {
          'cmd': dataType,
          'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        };
      }
      try {
        final json = await s.request(
          'POST',
          ApiPath.sendCustomCommand,
          body: {
            PlatformField.deviceId: device.deviceId,
            PlatformField.topic: topic,
            PlatformField.payload: jsonEncode(payload),
          },
          // 自定义指令接口会校验设备归属，必须带设备所在租户，
          // 否则报"设备不属于当前租户"。
          visitTenantId: device.tenantId,
        );
        lastData = PlatformReader.asMap(json[PlatformField.data]);
        AppLogger.instance.command(
          '自定义指令 dataType=$dataType | ${device.sn} | 平台=${s.cfg.displayName}',
        );
      } catch (e) {
        AppLogger.instance.error('平台 ${s.cfg.displayName} 自定义指令失败：$e');
      }
    }
    return DispatchOutcome(
      data: lastData,
      platformIndex: lastIndex,
      platformName: _sessions[lastIndex].cfg.displayName,
      platformId: _sessions[lastIndex].cfg.id,
      rejected: false,
      tried: tried,
    );
  }

  // ---------------------------------------------------------------- 回执

  /// 取该设备当前最新一条回执的 id，作为"本次下发之后的新回执"的基线。
  /// 平台的 createTime 只精确到秒，用客户端毫秒时间比较会漏掉刚下发的回执，
  /// 而 id 是自增的，精确可靠。
  Future<int> latestCommandId({
    required String sn,
    int? visitTenantId,
  }) async {
    try {
      final json = await _requestAny(
        'GET',
        ApiPath.commandPage,
        query: {ApiParam.pageNo: 1, ApiParam.pageSize: 1, PlatformField.sn: sn},
        visitTenantId: visitTenantId,
      );
      final rows = _rows(json);
      if (rows.isEmpty) return 0;
      return PlatformReader.asIntOr(rows.first[PlatformField.id], 0);
    } catch (e) {
      AppLogger.instance.error('获取回执基线失败（将退回时间过滤）：$e');
      return 0;
    }
  }

  /// 取该设备最新一条心跳的 id。
  ///
  /// 用途：自定义指令在新平台上的指令记录会一直停在 status=0，
  /// 设备其实已经应答（心跳表出现了新记录），但平台不会把它标成成功。
  /// 所以用"心跳 id 是否增长"来证明指令确实到达了设备，比等回执可靠。
  Future<int> latestHeartbeatId(String sn) async {
    try {
      final json = await _requestAny(
        'GET',
        ApiPath.heartbeatPage,
        query: {ApiParam.pageNo: 1, ApiParam.pageSize: 1, PlatformField.sn: sn},
      );
      final rows = _rows(json);
      if (rows.isEmpty) return 0;
      return PlatformReader.asIntOr(rows.first[PlatformField.id], 0);
    } catch (e) {
      AppLogger.instance.error('获取心跳基线失败：$e');
      return 0;
    }
  }

  Future<CommandAck?> waitCommandAck({
    required String sn,
    required int sinceMs,
    required String command,
    int? visitTenantId,
    int baselineId = 0,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    // 平台 createTime 只到秒，客户端毫秒时间在同一秒内必然更大，
    // 向下取整到秒并留 3 秒容差，作为没有 id 基线时的兜底过滤。
    final sinceLowerBound = (sinceMs ~/ 1000) * 1000 - 3000;
    final deadline = DateTime.now().add(timeout);
    var scanned = 0;
    var matched = 0;
    while (DateTime.now().isBefore(deadline)) {
      final json = await _requestAny(
        'GET',
        ApiPath.commandPage,
        // 必须带 sn 让服务端过滤：全平台有 8 万+条指令，只拉前 100 条再本地过滤
        // 会把目标设备的回执挤掉，导致误判"超时未收到回执"。
        query: {
          ApiParam.pageNo: 1,
          ApiParam.pageSize: 100,
          PlatformField.sn: sn,
        },
        visitTenantId: visitTenantId,
      );
      final rows = _rows(json);
      scanned = rows.length;
      for (final row in rows) {
        // 保险：服务端已按 sn 过滤，这里再做一次本地校验。
        if (row[PlatformField.sn]?.toString() != sn) continue;
        final id = PlatformReader.asIntOr(row[PlatformField.id], 0);
        if (baselineId > 0) {
          // 只认本次下发之后新增的回执。
          if (id <= baselineId) continue;
        } else {
          final createTime =
              PlatformReader.asIntOr(row[PlatformField.createTime], 0);
          if (createTime < sinceLowerBound) continue;
        }
        if (row[PlatformField.command]?.toString() != command) continue;
        matched++;
        final ack = CommandAck.fromJson(row);
        // status=0 是刚下发还没应答的中间态，继续等它变成终态。
        if (ack.settled) return ack;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    // 超时后做最后一次扫描：把平台给出的准确原因
    // （设备未连接当前环境 MQTT / 设备不在线等）挖出来返回，
    // 避免用户只看到一句无用的"等待回执超时"。
    final last = await _latestAckForDevice(
      sn: sn,
      command: command,
      visitTenantId: visitTenantId,
      baselineId: baselineId,
      sinceLowerBound: sinceLowerBound,
    );
    if (last != null) {
      AppLogger.instance.info(
        '回执延迟到达：$command | id=${last.id} status=${last.status} '
        '原因=${last.failReason ?? '-'} | 扫描 $scanned 条 | 命令匹配 $matched 条',
      );
      return last;
    }
    AppLogger.instance.error(
      '回执超时：$command | 扫描 $scanned 条 | 命令匹配 $matched 条 | 基线id=$baselineId',
    );
    return null;
  }

  /// 取该设备在本次下发之后、且命令匹配的最新一条【已终结】回执。
  /// 只返回已终结（success/failed）的记录，避免把 status=0 的中间态
  /// 当成结论抛给用户，那样只会显示一条错误的失败原因。
  Future<CommandAck?> _latestAckForDevice({
    required String sn,
    required String command,
    int? visitTenantId,
    int baselineId = 0,
    required int sinceLowerBound,
  }) async {
    try {
      final json = await _requestAny(
        'GET',
        ApiPath.commandPage,
        query: {
          ApiParam.pageNo: 1,
          ApiParam.pageSize: 100,
          PlatformField.sn: sn,
        },
        visitTenantId: visitTenantId,
      );
      CommandAck? newest;
      for (final row in _rows(json)) {
        if (row[PlatformField.sn]?.toString() != sn) continue;
        final id = PlatformReader.asIntOr(row[PlatformField.id], 0);
        if (baselineId > 0) {
          if (id <= baselineId) continue;
        } else {
          final createTime =
              PlatformReader.asIntOr(row[PlatformField.createTime], 0);
          if (createTime < sinceLowerBound) continue;
        }
        if (row[PlatformField.command]?.toString() != command) continue;
        final ack = CommandAck.fromJson(row);
        if (!ack.settled) continue;
        if (newest == null || ack.id > newest.id) newest = ack;
      }
      return newest;
    } catch (e) {
      AppLogger.instance.error('兜底读取最新回执失败：$e');
      return null;
    }
  }

  // ---------------------------------------------------------------- 音频

  Future<File> downloadAudio({
    required int audioId,
    required int tenantId,
    required File output,
  }) async {
    final s = _sessions[_primaryIndex];
    final response = await s.sendBinary(
      ApiPath.audioDownload,
      query: {
        ApiParam.refType: ApiParam.refTypeSlice,
        PlatformField.id: '$audioId',
      },
      visitTenantId: tenantId,
    );
    if (response.statusCode >= 400) {
      throw ApiException('音频下载失败：HTTP ${response.statusCode}');
    }
    final bytes = await response.stream.toBytes();
    final contentType = response.headers[ApiHeaders.contentType] ?? '';
    if (!looksLikeAudio(bytes)) {
      // 不拦下来就会把 JSON 错误体存成 .ogg，等到分析阶段才由
      // MediaExtractor 报 Failed to instantiate extractor，真实原因全丢了。
      throw ApiException(badAudioMessage(bytes, contentType));
    }
    await output.parent.create(recursive: true);
    await output.writeAsBytes(bytes, flush: true);
    AppLogger.instance.info(
      '音频下载完成：${output.path}（${bytes.length} 字节，$contentType）',
    );
    return output;
  }

  /// 测试某个平台是否能登录（平台管理页"测试连接"用）。
  Future<String> testPlatform(PlatformConfig cfg) => PlatformSession.probe(cfg);

  void close() {
    for (final s in _sessions) {
      s.close();
    }
  }
}

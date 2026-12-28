import 'package:shared_preferences/shared_preferences.dart';

import '../common_config.dart';

/// 本机云盘流量配额快照（按单个 App 本地统计，每 30 天重置一次）。
///
/// 说明：坚果云没有可用的真实流量查询接口（网页 `getUserInfo` 只认网页 Cookie，
/// WebDAV 应用密码拿不到），所以改为**本机实际收发字节统计**：
/// - 上传上限默认 100 MB / 周期，下载上限默认 300 MB / 周期；
/// - 周期默认 30 天，从首次记录起算，到期自动清零重新计数；
/// - 任一方向超限后，WebDAV 请求会被拦下，需在「更多 → 本机流量」输入密码解锁，
///   输入一次密码后放行 24 小时（24 小时内不再要求重复输入；到期仍超限则重新拦截）。
class TrafficQuotaSnapshot {
  const TrafficQuotaSnapshot({
    required this.periodStartMs,
    required this.uploadUsedBytes,
    required this.downloadUsedBytes,
    required this.uploadLimitBytes,
    required this.downloadLimitBytes,
    required this.periodDays,
    required this.unlockUntilMs,
    required this.nowMs,
  });

  final int periodStartMs;
  final int uploadUsedBytes;
  final int downloadUsedBytes;
  final int uploadLimitBytes;
  final int downloadLimitBytes;
  final int periodDays;

  /// 解锁截止时间（毫秒时间戳；0 = 本周期未解锁/已重置）。
  final int unlockUntilMs;
  final int nowMs;

  static const int _dayMs = 24 * 60 * 60 * 1000;

  DateTime get periodStart =>
      DateTime.fromMillisecondsSinceEpoch(periodStartMs);
  DateTime get periodEnd =>
      DateTime.fromMillisecondsSinceEpoch(periodStartMs + periodDays * _dayMs);
  DateTime? get unlockUntil =>
      unlockUntilMs > 0 ? DateTime.fromMillisecondsSinceEpoch(unlockUntilMs) : null;

  int get uploadRemainingBytes =>
      uploadUsedBytes >= uploadLimitBytes ? 0 : uploadLimitBytes - uploadUsedBytes;
  int get downloadRemainingBytes =>
      downloadUsedBytes >= downloadLimitBytes
          ? 0
          : downloadLimitBytes - downloadUsedBytes;

  bool get uploadExceeded => uploadUsedBytes >= uploadLimitBytes;
  bool get downloadExceeded => downloadUsedBytes >= downloadLimitBytes;
  bool get isExceeded => uploadExceeded || downloadExceeded;

  /// 是否处于解锁放行期（24 小时）。
  bool get unlocked => unlockUntilMs > nowMs;

  /// 已超限且未解锁 → 需要输入密码才能继续使用。
  bool get blocked => isExceeded && !unlocked;
}

/// 本机流量配额服务接口。
abstract class TrafficQuotaService {
  /// 上传上限（字节），默认 100 MB。
  int get uploadLimitBytes;

  /// 下载上限（字节），默认 300 MB。
  int get downloadLimitBytes;

  /// 重置周期天数，默认 30 天。
  int get periodDays;

  /// 密码解锁后的放行时长，默认 24 小时（24 小时内免输密码）。
  Duration get unlockDuration;

  /// 当前周期快照（内存缓存，首次读 SharedPreferences）。
  Future<TrafficQuotaSnapshot> snapshot();

  /// 记录一次上传实际字节数。
  Future<void> recordUpload(int bytes);

  /// 记录一次下载实际字节数。
  Future<void> recordDownload(int bytes);

  /// 输入解锁密码；正确则放行 [unlockDuration] 并返回 true。
  Future<bool> unlock(String password);

  /// 被拦截时返回提示文案；可继续使用返回 null。
  Future<String?> blockReason();
}

/// 基于 SharedPreferences 的本机流量配额实现（单 App 本地统计）。
class LocalTrafficQuotaService implements TrafficQuotaService {
  LocalTrafficQuotaService(
    this.config, {
    this.uploadLimitBytes = defaultUploadLimitBytes,
    this.downloadLimitBytes = defaultDownloadLimitBytes,
    this.periodDays = defaultPeriodDays,
    this.unlockDuration = const Duration(hours: 24),
  });

  /// 100 MB。
  static const int defaultUploadLimitBytes = 100 * 1024 * 1024;

  /// 300 MB。
  static const int defaultDownloadLimitBytes = 300 * 1024 * 1024;

  /// 30 天重置一次。
  static const int defaultPeriodDays = 30;

  static const int _dayMs = 24 * 60 * 60 * 1000;

  static const String _keyPeriodStart = 'common_traffic_period_start_ms';
  static const String _keyUploadUsed = 'common_traffic_upload_used_bytes';
  static const String _keyDownloadUsed = 'common_traffic_download_used_bytes';
  static const String _keyUnlockUntil = 'common_traffic_unlock_until_ms';

  final CommonConfig config;

  @override
  final int uploadLimitBytes;

  @override
  final int downloadLimitBytes;

  @override
  final int periodDays;

  @override
  final Duration unlockDuration;

  SharedPreferences? _prefs;
  bool _loaded = false;
  Future<void>? _loading;

  int _periodStartMs = 0;
  int _uploadUsed = 0;
  int _downloadUsed = 0;
  int _unlockUntilMs = 0;

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final pending = _loading;
    if (pending != null) return pending;
    final future = _doLoad();
    _loading = future;
    try {
      await future;
    } finally {
      _loading = null;
    }
  }

  Future<void> _doLoad() async {
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;
    _periodStartMs = prefs.getInt(_keyPeriodStart) ?? 0;
    _uploadUsed = prefs.getInt(_keyUploadUsed) ?? 0;
    _downloadUsed = prefs.getInt(_keyDownloadUsed) ?? 0;
    _unlockUntilMs = prefs.getInt(_keyUnlockUntil) ?? 0;
    _loaded = true;
    final changed = await _rolloverIfNeeded();
    if (changed) await _persistAll();
  }

  /// 满 [periodDays] 天重置本周期已用量与解锁状态；返回是否发生了重置。
  Future<bool> _rolloverIfNeeded() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final periodMs = periodDays * _dayMs;
    if (_periodStartMs <= 0) {
      _periodStartMs = now;
      return true;
    }
    if (now - _periodStartMs >= periodMs) {
      _periodStartMs = now;
      _uploadUsed = 0;
      _downloadUsed = 0;
      _unlockUntilMs = 0;
      return true;
    }
    return false;
  }

  Future<void> _persistAll() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setInt(_keyPeriodStart, _periodStartMs);
    await prefs.setInt(_keyUploadUsed, _uploadUsed);
    await prefs.setInt(_keyDownloadUsed, _downloadUsed);
    await prefs.setInt(_keyUnlockUntil, _unlockUntilMs);
  }

  @override
  Future<TrafficQuotaSnapshot> snapshot() async {
    await _ensureLoaded();
    if (await _rolloverIfNeeded()) {
      await _persistAll();
    }
    return TrafficQuotaSnapshot(
      periodStartMs: _periodStartMs,
      uploadUsedBytes: _uploadUsed,
      downloadUsedBytes: _downloadUsed,
      uploadLimitBytes: uploadLimitBytes,
      downloadLimitBytes: downloadLimitBytes,
      periodDays: periodDays,
      unlockUntilMs: _unlockUntilMs,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  @override
  Future<void> recordUpload(int bytes) async {
    if (bytes <= 0) return;
    await _ensureLoaded();
    if (await _rolloverIfNeeded()) await _persistAll();
    _uploadUsed += bytes;
    await _prefs?.setInt(_keyUploadUsed, _uploadUsed);
  }

  @override
  Future<void> recordDownload(int bytes) async {
    if (bytes <= 0) return;
    await _ensureLoaded();
    if (await _rolloverIfNeeded()) await _persistAll();
    _downloadUsed += bytes;
    await _prefs?.setInt(_keyDownloadUsed, _downloadUsed);
  }

  @override
  Future<bool> unlock(String password) async {
    await _ensureLoaded();
    if (await _rolloverIfNeeded()) await _persistAll();
    final expected = config.trafficUnlockPassword.trim();
    if (expected.isEmpty || password.trim() != expected) return false;
    _unlockUntilMs = DateTime.now().millisecondsSinceEpoch +
        unlockDuration.inMilliseconds;
    await _prefs?.setInt(_keyUnlockUntil, _unlockUntilMs);
    return true;
  }

  @override
  Future<String?> blockReason() async {
    final snap = await snapshot();
    if (!snap.blocked) return null;
    return '本机云盘流量已超限（本周期上传 ${formatTrafficBytes(snap.uploadUsedBytes)}/'
        '${formatTrafficBytes(snap.uploadLimitBytes)}，下载 '
        '${formatTrafficBytes(snap.downloadUsedBytes)}/'
        '${formatTrafficBytes(snap.downloadLimitBytes)}），'
        '请到「更多 → 本机流量」输入密码解锁后继续';
  }
}

/// 字节数显示：B / KB / MB / GB。
String formatTrafficBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

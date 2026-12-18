import 'dart:convert';

import '../config/common_config.dart';
import '../webdav/dav_client.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';
import 'update_models.dart';

/// 软件更新能力接口。
///
/// - 自己更新：列 `{app}/update/`，取 `{app}-v主.次.修.zip` 最大版本；
/// - 内测分支：输入密码解锁后，发现并下载其他系列 App（架构文档 §7）。
abstract class UpdateService {
  /// 内测版本是否已解锁（解锁状态仅保存在内存，重启 App 需重新输入）。
  bool get betaUnlocked;

  /// 检查本 App 是否有新版本。
  Future<UpdateCheckResult> checkSelfUpdate();

  /// 校验内测密码；通过后 [betaUnlocked] 置为 true。
  Future<BetaAccessResult> unlockBeta(String password);

  /// 重新锁定内测版本。
  void lockBeta();

  /// 发现总目录下的其他系列 App（仅在 [betaUnlocked] 为 true 时可调用）。
  Future<List<RemoteApp>> discoverOtherApps();

  /// 下载升级包 zip 到本地缓存，返回本地路径（下一轮实现）。
  Future<String> downloadReleaseZip(
    AppRelease release, {
    void Function(int received, int? total)? onProgress,
  });

  /// 流式解压 zip，只取出其中的 `.apk`，返回 apk 本地路径（下一轮实现）。
  Future<String> extractApk(String zipPath);

  /// 调系统安装器安装 APK（下一轮实现）。
  Future<void> installApk(String apkPath);
}

/// 基于坚果云 WebDAV 的默认实现。
class WebDavUpdateService implements UpdateService {
  WebDavUpdateService({required this.dav, required this.config});

  final DavClient dav;
  final CommonConfig config;

  bool _betaUnlocked = false;

  @override
  bool get betaUnlocked => _betaUnlocked;

  static final RegExp _zipPattern =
      RegExp(r'^(.+)-v(\d+\.\d+\.\d+)\.(?:zip|apk)$');
  static final RegExp _discoverZipPattern =
      RegExp(r'^(.+)-v(\d+\.\d+\.\d+)\.zip$');

  @override
  Future<UpdateCheckResult> checkSelfUpdate() async {
    final current =
        SemanticVersion.tryParse(config.appVersion) ??
            const SemanticVersion(0, 0, 0);
    final dir = DavPaths.updateDir(config.appCode);
    final List<DavEntry> entries;
    try {
      entries = await dav.propfind(dir);
    } on DavException catch (e) {
      if (e.statusCode == 404) {
        return UpdateCheckResult(
          currentVersion: current,
          hasUpdate: false,
          message: '云端还没有升级包目录（$dir）',
        );
      }
      rethrow;
    }

    AppRelease? best;
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      final match = _zipPattern.firstMatch(entry.name);
      if (match == null) continue;
      if (match.group(1) != config.appCode) continue;
      final version = SemanticVersion.tryParse(match.group(2)!);
      if (version == null) continue;
      if (best == null || version > best.version) {
        best = AppRelease(
          appCode: config.appCode,
          version: version,
          fileName: entry.name,
          path: '$dir/${entry.name}',
          sizeBytes: entry.size,
        );
      }
    }

    if (best == null) {
      return UpdateCheckResult(
        currentVersion: current,
        hasUpdate: false,
        message: '云端没有找到 ${config.appCode}-v*.zip 升级包',
      );
    }
    final hasUpdate = best.version > current;
    return UpdateCheckResult(
      currentVersion: current,
      latest: best,
      hasUpdate: hasUpdate,
      message: hasUpdate
          ? '发现新版本 v${best.version}'
          : '已是最新版本（云端最高 v${best.version}）',
    );
  }

  @override
  Future<BetaAccessResult> unlockBeta(String password) async {
    if (config.betaPassword.isEmpty) {
      _betaUnlocked = false;
      return const BetaAccessResult(
        granted: false,
        message: '未配置内测密码（打包时通过 BETA_PASSWORD 注入）',
      );
    }
    if (password.trim() != config.betaPassword) {
      _betaUnlocked = false;
      return const BetaAccessResult(granted: false, message: '内测密码不正确');
    }
    _betaUnlocked = true;
    return const BetaAccessResult(granted: true, message: '内测版本已解锁');
  }

  @override
  void lockBeta() {
    _betaUnlocked = false;
  }

  @override
  Future<List<RemoteApp>> discoverOtherApps() async {
    if (!_betaUnlocked) {
      throw const CommonModuleException('请先输入内测密码解锁');
    }
    final List<DavEntry> top;
    try {
      top = await dav.propfind('');
    } on DavException catch (e) {
      if (e.statusCode == 404) return const [];
      rethrow;
    }

    final apps = <RemoteApp>[];
    for (final entry in top) {
      if (!entry.isDirectory) continue;
      if (entry.name == config.rootDir || entry.name == config.appCode) {
        continue;
      }
      final appCode = entry.name;
      final updateDir = DavPaths.updateDir(appCode);
      List<DavEntry> files;
      try {
        files = await dav.propfind(updateDir);
      } on DavException catch (e) {
        // 没有 update/ 的目录（例如共享只读 LXHL_anomaly_stats/）直接跳过。
        if (e.statusCode == 404) continue;
        rethrow;
      }
      AppRelease? best;
      for (final f in files) {
        if (f.isDirectory) continue;
        final match = _discoverZipPattern.firstMatch(f.name);
        if (match == null || match.group(1) != appCode) continue;
        final version = SemanticVersion.tryParse(match.group(2)!);
        if (version == null) continue;
        if (best == null || version > best.version) {
          best = AppRelease(
            appCode: appCode,
            version: version,
            fileName: f.name,
            path: '$updateDir/${f.name}',
            sizeBytes: f.size,
          );
        }
      }
      if (best == null) continue;

      var displayName = appCode;
      var description = '';
      var packageName = '';
      try {
        final raw = await dav.getBytes(DavPaths.metaFile(appCode));
        final decoded = const Utf8Decoder(allowMalformed: true).convert(raw);
        final json = const JsonDecoder().convert(decoded);
        if (json is Map<String, dynamic>) {
          final nameRaw = json['name'];
          if (nameRaw is String && nameRaw.trim().isNotEmpty) {
            displayName = nameRaw.trim();
          }
          final descRaw = json['desc'];
          if (descRaw is String) description = descRaw.trim();
          final pkgRaw = json['packageName'];
          if (pkgRaw is String) packageName = pkgRaw.trim();
        }
      } catch (_) {
        // meta.json 可选，没有就用目录名。
      }
      apps.add(
        RemoteApp(
          appCode: appCode,
          displayName: displayName,
          latest: best,
          description: description,
          packageName: packageName,
        ),
      );
    }
    apps.sort((a, b) => a.appCode.compareTo(b.appCode));
    return apps;
  }

  @override
  Future<String> downloadReleaseZip(
    AppRelease release, {
    void Function(int received, int? total)? onProgress,
  }) {
    throw UnimplementedError('待下一轮实现：下载升级包 zip 到缓存目录');
  }

  @override
  Future<String> extractApk(String zipPath) {
    throw UnimplementedError('待下一轮实现：流式解压 zip 并取出 .apk');
  }

  @override
  Future<void> installApk(String apkPath) {
    throw UnimplementedError('待下一轮实现：调系统安装器安装 APK');
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../common_config.dart';
import '../webdav/dav_client.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';
import 'native_apk_installer.dart';
import 'update_models.dart';

/// 软件更新能力接口。
///
/// - 自己更新：列 `{app}/update/`，取 `{app}-v主.次.修.zip` 最大版本；
/// - 内测分支：输入密码解锁后，发现并下载其他系列 App（架构文档 §7）；
/// - 下载→流式解压取出 apk→调系统安装器（架构文档 §6.1）。
abstract class UpdateService {
  /// 内测版本是否已解锁（解锁状态仅保存在内存，重启 App 需重新输入）。
  bool get betaUnlocked;

  /// 检查本 App 是否有新版本。
  Future<UpdateCheckResult> checkSelfUpdate();

  /// 拉取本 App 的更新记录 `{app}/update/更新记录.txt`（纯文本原样返回，不解析）。
  ///
  /// 404 / 文件为空返回空串；读取容忍 UTF-8 BOM。失败时由调用方决定是否降级为
  /// 「暂无更新说明」（不阻断更新）。
  Future<String> fetchChangelog();

  /// 启动时每天最多检查一次自己是否有更新；当天已检查过返回 null。
  Future<UpdateCheckResult?> autoCheckDaily();

  /// 校验内测密码；通过后 [betaUnlocked] 置为 true。
  Future<BetaAccessResult> unlockBeta(String password);

  /// 重新锁定内测版本。
  void lockBeta();

  /// 发现总目录下的其他系列 App（仅在 [betaUnlocked] 为 true 时可调用）。
  Future<List<RemoteApp>> discoverOtherApps();

  /// 下载升级包 zip 到本地缓存，返回本地路径。
  ///
  /// 同版本包已在缓存且大小对得上 → 直接复用，不重复消耗下载流量。
  Future<String> downloadReleaseZip(
    AppRelease release, {
    void Function(int received, int? total)? onProgress,
  });

  /// 流式解压 zip，只取出其中的 `.apk`，返回 apk 本地路径。
  Future<String> extractApk(String zipPath);

  /// 调系统安装器安装 APK（Android 需用户在系统弹窗点「安装」）。
  Future<void> installApk(String apkPath);

  /// 把已解压的 APK 导出到手机「下载」目录（不安装），返回保存位置。
  ///
  /// [fileName] 不传时沿用 APK 原文件名。
  Future<String> exportApk(String apkPath, {String? fileName});
}

/// 基于坚果云 WebDAV 的默认实现。
class WebDavUpdateService implements UpdateService {
  WebDavUpdateService({
    required this.dav,
    required this.config,
    ApkInstaller? installer,
  }) : installer = installer ?? const MethodChannelApkInstaller();

  final DavClient dav;
  final CommonConfig config;
  final ApkInstaller installer;

  bool _betaUnlocked = false;

  @override
  bool get betaUnlocked => _betaUnlocked;

  /// 最近一次自动检查的日期（SharedPreferences 键）。
  static const String _lastCheckDayKey = 'common_update_last_check_day';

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
  Future<String> fetchChangelog() async {
    final List<int> bytes;
    try {
      bytes = await dav.getBytes(DavPaths.updateChangelog(config.appCode));
    } on DavException catch (e) {
      if (e.statusCode == 404) return '';
      rethrow;
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    // 读取容忍 BOM；内容原样返回（不解析、不剪切换行）。
    return text.startsWith('\uFEFF') ? text.substring(1) : text;
  }

  @override
  Future<UpdateCheckResult?> autoCheckDaily() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final today = '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    if (prefs.getString(_lastCheckDayKey) == today) return null;
    // 先记下日期：当天无论成功失败都不再自动发第二次请求（每天最多 1 次）。
    await prefs.setString(_lastCheckDayKey, today);
    return checkSelfUpdate();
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

  Future<Directory> _workDir() async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/common_update');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  @override
  Future<String> downloadReleaseZip(
    AppRelease release, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final dir = await _workDir();
    final safeName =
        release.fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final target = File('${dir.path}/$safeName');

    // 同版本包已经在缓存里（上次下好没装 / 失败保留），直接复用不重下。
    if (await target.exists()) {
      final size = await target.length();
      if (size > 0 && (release.sizeBytes == null || size == release.sizeBytes)) {
        onProgress?.call(size, release.sizeBytes ?? size);
        return target.path;
      }
      await target.delete();
    }

    final part = File('${target.path}.part');
    if (await part.exists()) {
      await part.delete();
    }
    try {
      await dav.downloadToFile(release.path, part.path, onProgress: onProgress);
      final got = await part.length();
      if (release.sizeBytes != null && got != release.sizeBytes) {
        throw CommonModuleException(
          '升级包大小不一致：云端 ${release.sizeBytes} 字节，实际下载 $got 字节',
        );
      }
      if (got <= 0) {
        throw const CommonModuleException('下载到的升级包是空文件');
      }
      if (await target.exists()) {
        await target.delete();
      }
      await part.rename(target.path);
      return target.path;
    } catch (_) {
      // 半截文件不保留，避免下次误当完整包；完整 zip 才保留复用。
      if (await part.exists()) {
        try {
          await part.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  @override
  Future<String> extractApk(String zipPath) async {
    // 兼容旧命名：云端直接放 .apk（不是 zip）时无需解压。
    if (zipPath.toLowerCase().endsWith('.apk')) {
      final apk = File(zipPath);
      if (await apk.exists() && await apk.length() > 0) return zipPath;
      throw const CommonModuleException('升级包 APK 不存在或为空文件');
    }
    final dir = await _workDir();
    final outDir = Directory('${dir.path}/apk');
    if (await outDir.exists()) {
      await outDir.delete(recursive: true);
    }
    await outDir.create(recursive: true);
    return installer.extractApkFromZip(zipPath, outDir.path);
  }

  @override
  Future<void> installApk(String apkPath) {
    return installer.installApk(apkPath);
  }

  @override
  Future<String> exportApk(String apkPath, {String? fileName}) {
    return installer.exportApk(apkPath, fileName: fileName);
  }
}

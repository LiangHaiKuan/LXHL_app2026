import 'package:flutter/services.dart';

import '../webdav/dav_models.dart';

/// 系统安装桥接：流式解压 zip 取出 `.apk`，再调起 Android 系统安装器。
///
/// 抽成接口是为了让 `UpdateService` 与平台无关，换实现（测试/其它平台）方便。
abstract class ApkInstaller {
  /// 把 [zipPath] 里的唯一 `.apk` 解到 [outDir]，返回 apk 本地路径。
  ///
  /// 必须是流式解压（升级包 20~50MB，整包读进内存容易 OOM），且只取 `.apk`、
  /// 校验解出路径在 [outDir] 内（防 zip slip）。
  Future<String> extractApkFromZip(String zipPath, String outDir);

  /// 调系统安装器；Android 不允许静默安装，用户需在系统弹窗点「安装」。
  Future<void> installApk(String apkPath);

  /// 把已解压的 APK 导出到手机「下载」目录，返回保存位置（如 `Download/xxx.apk`）。
  ///
  /// [fileName] 不传时沿用 APK 原文件名。
  Future<String> exportApk(String apkPath, {String? fileName});
}

/// Android 原生实现：通道 `common/native_updater`，原生代码在 `ci/MainActivity.kt`
/// （`ci/AndroidManifest.xml` 里配了 `REQUEST_INSTALL_PACKAGES` 与 FileProvider）。
class MethodChannelApkInstaller implements ApkInstaller {
  const MethodChannelApkInstaller();

  static const MethodChannel _channel = MethodChannel('common/native_updater');

  @override
  Future<String> extractApkFromZip(String zipPath, String outDir) async {
    try {
      final path = await _channel.invokeMethod<String>('extractApk', {
        'zipPath': zipPath,
        'outDir': outDir,
      });
      if (path == null || path.isEmpty) {
        throw const CommonModuleException('解压升级包失败：原生端没有返回 APK 路径');
      }
      return path;
    } on PlatformException catch (e) {
      throw CommonModuleException('解压升级包失败：${e.message ?? e.code}');
    } on MissingPluginException {
      throw const CommonModuleException(
        '当前 App 未接入原生安装桥（common/native_updater）',
      );
    }
  }

  @override
  Future<void> installApk(String apkPath) async {
    try {
      await _channel.invokeMethod<bool>('installApk', {'apkPath': apkPath});
    } on PlatformException catch (e) {
      throw CommonModuleException(
        e.message ?? '调起系统安装器失败（${e.code}）',
      );
    } on MissingPluginException {
      throw const CommonModuleException(
        '当前 App 未接入原生安装桥（common/native_updater）',
      );
    }
  }

  @override
  Future<String> exportApk(String apkPath, {String? fileName}) async {
    try {
      final path = await _channel.invokeMethod<String>('exportApk', {
        'apkPath': apkPath,
        if (fileName != null && fileName.isNotEmpty) 'fileName': fileName,
      });
      if (path == null || path.isEmpty) {
        throw const CommonModuleException('导出 APK 失败：原生端没有返回保存位置');
      }
      return path;
    } on PlatformException catch (e) {
      throw CommonModuleException('导出 APK 失败：${e.message ?? e.code}');
    } on MissingPluginException {
      throw const CommonModuleException(
        '当前 App 未接入原生导出桥（common/native_updater）',
      );
    }
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../common_config.dart';
import '../webdav/dav_client.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';

/// 通用配置上传/下载库接口（只做原样文本读写，**不解析 JSON**）。
///
/// - 云端路径：`{app}/config/default.json`；
/// - 下载：GET 云端原文，可保存为本地文件（[saveLocalConfigText]）；
/// - 上传：把本地原文 PUT 覆盖云端，需要输入配置密码 [`CommonConfig.configSyncPassword`]
///   （默认 `lhk`）；
/// - JSON 具体字段含义与参数生效由各 App 读取原文后自行解析。
abstract class ConfigSyncService {
  /// 云端配置相对路径，例如 `C3-4G/config/default.json`。
  String get cloudConfigPath;

  /// 从云端读取配置原文（去掉 UTF-8 BOM，不解析 JSON）。
  Future<String> fetchCloudConfigText();

  /// 把本地配置原文上传覆盖云端；[password] 必须等于配置密码（默认 `lhk`）。
  Future<void> pushLocalConfigText(String text, {required String password});

  /// 读取本地保存的配置原文；不存在返回 null。
  Future<String?> loadLocalConfigText();

  /// 把配置原文保存到本地（供 App 层解析使用，或作为上传源）。
  Future<void> saveLocalConfigText(String text);

  /// 本地配置原文文件路径。
  Future<String> localConfigPath();
}

/// 基于坚果云 WebDAV 的默认实现。
class WebDavConfigSyncService implements ConfigSyncService {
  WebDavConfigSyncService({required this.dav, required this.config});

  final DavClient dav;
  final CommonConfig config;

  @override
  String get cloudConfigPath => DavPaths.defaultConfig(config.appCode);

  Future<File> _localFile() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/common/config_sync');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}/default.json');
  }

  @override
  Future<String> fetchCloudConfigText() async {
    final bytes = await dav.getBytes(cloudConfigPath);
    var text = utf8.decode(bytes, allowMalformed: true);
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    return text;
  }

  @override
  Future<void> pushLocalConfigText(
    String text, {
    required String password,
  }) async {
    final expected = config.configSyncPassword;
    if (expected.isEmpty) {
      throw const CommonModuleException('未配置通用配置上传密码');
    }
    if (password.trim() != expected) {
      throw const CommonModuleException('配置上传密码不正确');
    }
    await dav.putBytes(
      cloudConfigPath,
      utf8.encode(text),
      contentType: 'application/json; charset=utf-8',
    );
  }

  @override
  Future<String?> loadLocalConfigText() async {
    final file = await _localFile();
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    var text = utf8.decode(bytes, allowMalformed: true);
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    return text;
  }

  @override
  Future<void> saveLocalConfigText(String text) async {
    final file = await _localFile();
    await file.writeAsString(text, flush: true);
  }

  @override
  Future<String> localConfigPath() async {
    final file = await _localFile();
    return file.path;
  }
}

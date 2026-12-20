import 'dart:convert';

import '../webdav/dav_client.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';

/// 云 TXT 文本接口：所有 App **共用同一份** `LXHL_app_data/云TXT文本.TXT`，纯文本全量读写。
///
/// 约定（架构文档 §6.8）：
/// - 与「问题反馈」同一套用法：先拉取云端 → 在原文上继续写 → 点推送全量覆盖上传；
/// - 仅按钮触发，不做自动刷新 / 定时轮询；
/// - 拉取：GET `云TXT文本.TXT`，404 当空文本、读取容忍 BOM；
/// - 推送：PUT 全量覆盖，UTF-8 无 BOM。
abstract class CloudTxtService {
  /// 拉取云端共享文本；文件不存在返回空串。
  Future<String> fetchText();

  /// 全量覆盖推送共享文本。
  Future<void> pushText(String text);
}

class WebDavCloudTxtService implements CloudTxtService {
  WebDavCloudTxtService({required this.dav});

  final DavClient dav;

  String get _path => DavPaths.cloudTxtFile;

  @override
  Future<String> fetchText() async {
    final List<int> bytes;
    try {
      bytes = await dav.getBytes(_path);
    } on DavException catch (e) {
      if (e.statusCode == 404) return '';
      rethrow;
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    // 读取容忍 BOM。
    return text.startsWith('\uFEFF') ? text.substring(1) : text;
  }

  @override
  Future<void> pushText(String text) {
    return dav.putText(_path, text);
  }
}

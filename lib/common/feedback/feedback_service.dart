import 'dart:convert';

import '../config/common_config.dart';
import '../webdav/dav_client.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';

/// 问题反馈接口：每个 App 各自一份 `{app}/feedback.txt`，纯文本全量读写。
///
/// 约定（架构文档 §6.7）：
/// - 仅按钮触发，不做自动刷新 / 轮询；
/// - 拉取：GET `{app}/feedback.txt`，404 当空文本；
/// - 推送：PUT 全量覆盖，UTF-8 无 BOM。
abstract class FeedbackService {
  /// 拉取云端反馈文本；文件不存在返回空串。
  Future<String> fetchFeedback();

  /// 全量覆盖推送反馈文本。
  Future<void> pushFeedback(String text);
}

class WebDavFeedbackService implements FeedbackService {
  WebDavFeedbackService({required this.dav, required this.config});

  final DavClient dav;
  final CommonConfig config;

  String get _path => DavPaths.feedbackFile(config.appCode);

  @override
  Future<String> fetchFeedback() async {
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
  Future<void> pushFeedback(String text) {
    return dav.putText(_path, text);
  }
}

import 'package:flutter/material.dart';

import '../../widgets/section_card.dart';
import '../common_services.dart';
import '../webdav/dav_paths.dart';

/// 「问题反馈」独立页面（入口：更多 -> 通用基础模块 -> 问题反馈）。
///
/// 当前只搭好架构与接口，具体 UI（拉取/编辑/推送）下一轮接入
/// `services.feedback`。
class FeedbackPage extends StatelessWidget {
  const FeedbackPage({super.key, required this.services});

  final CommonServices services;

  @override
  Widget build(BuildContext context) {
    final cfg = services.config;
    return Scaffold(
      appBar: AppBar(
        title: const Text('问题反馈'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SectionCard(
            title: '反馈文件',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _line('云端路径', DavPaths.feedbackFile(cfg.appCode)),
                _line('格式', '纯文本 UTF-8（无 BOM），无长度限制'),
                _line(
                  '云盘凭证',
                  cfg.hasDavCredentials ? '已配置（${cfg.username}）' : '未配置',
                ),
              ],
            ),
          ),
          SectionCard(
            title: '功能（接口已就绪，页面待接入）',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                _BulletLine('进入页面 GET 一次 {app}/feedback.txt 并显示在文本框'),
                _BulletLine('只保留手动「刷新」按钮，不做自动刷新/定时轮询'),
                _BulletLine('「推送」按钮全量 PUT 覆盖云端 feedback.txt'),
                _BulletLine('GET 404 当作空文本；推送失败保留本地内容并提示重试'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12.5, color: Colors.blueGrey),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12.5, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _BulletLine extends StatelessWidget {
  const _BulletLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 6, right: 6),
            child: Icon(Icons.circle, size: 4, color: Colors.blueGrey),
          ),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 12,
                color: Colors.black87,
                height: 1.55,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

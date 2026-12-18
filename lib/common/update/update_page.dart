import 'package:flutter/material.dart';

import '../../widgets/section_card.dart';
import '../common_services.dart';
import '../webdav/dav_paths.dart';

/// 「软件更新」独立页面（入口：更多 -> 通用基础模块 -> 软件更新）。
///
/// 当前只搭好架构与接口，具体 UI 交互（检查更新/下载/解压/安装、内测密码
/// 解锁与发现其他系列 App）下一轮接入 `services.update`。
class UpdatePage extends StatelessWidget {
  const UpdatePage({super.key, required this.services});

  final CommonServices services;

  @override
  Widget build(BuildContext context) {
    final cfg = services.config;
    return Scaffold(
      appBar: AppBar(
        title: const Text('软件更新'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SectionCard(
            title: '当前版本',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _line('应用', '${cfg.appName}  v${cfg.appVersion}'),
                _line('App 代号', cfg.appCode),
                _line('升级包目录', DavPaths.updateDir(cfg.appCode)),
                _line(
                  '云盘凭证',
                  cfg.hasDavCredentials ? '已配置（${cfg.username}）' : '未配置',
                ),
              ],
            ),
          ),
          SectionCard(
            title: '本 App 更新（接口已就绪，页面待接入）',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                _BulletLine('检查更新：列 {app}/update/，取 {app}-v主.次.修.zip 最大版本'),
                _BulletLine('版本比较：数值比较（1.10.0 > 1.9.0），不大于本地版本不提示'),
                _BulletLine('下载升级包：zip 流式下载并核对 Content-Length'),
                _BulletLine('安装：流式解压只取 .apk → 系统安装器（需用户点确认）'),
              ],
            ),
          ),
          SectionCard(
            title: '内测版本（接口已就绪，页面待接入）',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                _BulletLine('输入内测密码解锁（密码由编译参数 BETA_PASSWORD 注入）'),
                _BulletLine('解锁后列总目录 → 逐个看 {目录}/update/ 是否有 {目录}-v*.zip'),
                _BulletLine('只列出真正有升级包的其他系列 App，可下载安装'),
                _BulletLine('不做自动刷新/轮询，所有下载均由用户手动触发'),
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
            width: 92,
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

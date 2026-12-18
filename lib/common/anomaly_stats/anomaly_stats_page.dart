import 'package:flutter/material.dart';

import '../../widgets/section_card.dart';
import '../common_services.dart';
import '../webdav/dav_paths.dart';

/// 「异常调查统计表」独立页面（入口：更多 -> 通用基础模块 -> 异常调查统计表）。
///
/// 当前只搭好架构与接口，具体 UI（手动刷新问卷表、展示问卷列表、打开
/// 飞书链接）下一轮接入 `services.anomalyStats`。
class AnomalyStatsPage extends StatelessWidget {
  const AnomalyStatsPage({super.key, required this.services});

  final CommonServices services;

  @override
  Widget build(BuildContext context) {
    final cfg = services.config;
    return Scaffold(
      appBar: AppBar(
        title: const Text('异常调查统计表'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SectionCard(
            title: '共享只读配置',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _line('云端路径', DavPaths.anomalyStatsConfig),
                _line('用途', '问卷代号（C3 / R4-6 / T11 …）→ 飞书问卷链接'),
                _line('权限', '所有 App 只读，管理员维护；App 不写此目录'),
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
                _BulletLine('仅手动「刷新」按钮 GET LXHL_anomaly_stats/config.json'),
                _BulletLine('解析 surveys：忽略 _ 注释字段，只接受 http/https 链接'),
                _BulletLine('展示问卷列表，点击用浏览器打开对应飞书问卷'),
                _BulletLine('失败/无网用本地缓存兜底；无缓存提示「异常统计配置暂不可用」'),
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

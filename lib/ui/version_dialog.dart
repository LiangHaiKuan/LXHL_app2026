import 'package:flutter/material.dart';

import '../common/common_services.dart';
import '../core/app_info.dart';

/// 版本信息弹窗：工程版本、分支、构建号、日志通道地址一次列清楚。
///
/// 「右上角三个点 → 版本」调用，与 C3-4G 等工程的版本弹窗保持一致。
Future<void> showVersionDialog(BuildContext context) {
  final debug = CommonServices.instance.debug;
  final cfg = debug.config;
  final rows = <String, String>{
    '应用': '$kAppName  v$kAppVersion',
    '包名': kAppId,
    '分支': cfg.branch,
    '构建号': cfg.buildTag,
    '构建模式': cfg.modeName,
    '日志通道': debug.running ? debug.address : '未开启',
  };
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('版本信息'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in rows.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 68,
                      child: Text(e.key,
                          style: const TextStyle(
                              fontSize: 13, color: Colors.blueGrey)),
                    ),
                    Expanded(
                      child: SelectableText(e.value,
                          style: const TextStyle(fontSize: 13)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

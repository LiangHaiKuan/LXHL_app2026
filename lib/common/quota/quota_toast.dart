import 'package:flutter/material.dart';

import 'cloud_quota_service.dart';

/// 启动浮窗：显示坚果云盘本月剩余上传 / 下载流量，2 秒后自动消失，不阻塞操作。
///
/// - 覆盖在页面顶部居中，`IgnorePointer` 不拦截点击；
/// - 未配置网页 Cookie / 查询失败时显示 `--（暂未接入）` 占位；
/// - 只在 App 打开时调一次，不做轮询。
Future<void> showCloudQuotaToast(
  BuildContext context,
  CloudQuotaService service,
) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  final quota = await service.fetchMonthlyTraffic();
  if (!context.mounted) return;
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      top: MediaQuery.of(context).padding.top + 12,
      left: 16,
      right: 16,
      child: IgnorePointer(
        child: Material(
          color: Colors.transparent,
          child: Center(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFCFD8DC)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x26000000),
                    blurRadius: 10,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '坚果云盘本月剩余流量',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF37474F),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    quota == null
                        ? '上传：--　下载：--（暂未接入）'
                        : '上传：${_formatBytes(quota.uploadRemainingBytes)}'
                            '　下载：${_formatBytes(quota.downloadRemainingBytes)}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF546E7A),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  await Future.delayed(const Duration(seconds: 2));
  try {
    if (entry.mounted) entry.remove();
  } catch (_) {
    // 页面已销毁时忽略。
  }
}

String _formatBytes(int? bytes) {
  if (bytes == null) return '--';
  if (bytes < 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

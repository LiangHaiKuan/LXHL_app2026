import 'package:flutter/material.dart';

import '../services/csv_auto_export.dart';
import 'section_card.dart';

/// 更多页里的 CSV 导出调试卡片（测试用）。
///
/// 显示 7 类 CSV 当前待导出（未导出）条数；点「全部导出一次」把各类型**全部记录**
/// 离线各导出一个 CSV 到 `C3OfflineExports/`（不上传、不改已导出标记）。
class CsvDebugExportCard extends StatefulWidget {
  const CsvDebugExportCard({super.key});

  @override
  State<CsvDebugExportCard> createState() => _CsvDebugExportCardState();
}

class _CsvDebugExportCardState extends State<CsvDebugExportCard> {
  bool _busy = false;
  String? _result;
  bool _isError = false;

  Future<void> _flushAll() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _result = null;
      _isError = false;
    });
    try {
      final files = await CsvAutoExport.instance.exportOfflineAllTypes(share: false);
      if (!mounted) return;
      if (files.isEmpty) {
        setState(() {
          _result = '没有可导出的记录：7 类 CSV 都还没有任何记录';
        });
      } else {
        final names = files
            .map((p) => p.replaceAll('\\', '/').split('/').last)
            .join('、');
        setState(() {
          _result = '已导出 ${files.length} 个文件：$names\n'
              '文件保存到 C3OfflineExports/（离线导出，不上传云端、不改已导出标记）。';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _result = '导出失败：$e';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'CSV导出调试（测试用）',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '测试时：新记录先记为「未导出」，未导出满 20 条或满 1 小时自动导出并立刻传云端；'
            '这里可随时手动把 7 类 CSV 的全部记录离线各导出一次（不上传云端）。',
            style: TextStyle(fontSize: 12.5, height: 1.45),
          ),
          const SizedBox(height: 8),
          AnimatedBuilder(
            animation: CsvAutoExport.instance,
            builder: (_, __) {
              final counts = CsvAutoExport.instance.pendingCounts();
              var total = 0;
              for (final v in counts.values) {
                total += v;
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in counts.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1.5),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.key,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                          Text(
                            '${entry.value} 条待导出',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: entry.value > 0
                                  ? Colors.orange.shade800
                                  : Colors.blueGrey,
                              fontWeight: entry.value > 0
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    '待导出合计 $total 条（满 20 条或满 1 小时自动导出）',
                    style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _busy ? null : _flushAll,
            icon: const Icon(Icons.file_upload_outlined),
            label: Text(_busy ? '导出中…' : '全部导出一次（导出全部记录）'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 42),
            ),
          ),
          if (_result != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _isError ? const Color(0xFFFFEBEE) : const Color(0xFFE8F5E9),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                _result!,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: _isError ? const Color(0xFFC62828) : const Color(0xFF2E7D32),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../series/product_series.dart';

/// 通用系列「选云端固件」前的「选择要升级的系列」页面。
///
/// 通用系列不限定产品系列，任何系列都能用它批量升级（含自营SN码系列、
/// R4-7 等特殊系列），所以坚果云固件库没有 `GENERIC/` 目录：
/// 先在这里选本次要升级的目标系列，再进入该系列的固件列表
/// （自营SN码系列随后还会再选型号 A4 / A4 Pro / A4 Plus / R4-6 / D1）。
class CloudSeriesSelectPage extends StatelessWidget {
  const CloudSeriesSelectPage({super.key});

  /// 可选的目标系列：云盘 `Batch-OTA/bin/` 下有独立目录的系列
  /// （排除通用系列自己）。
  static List<ProductSeries> get targets => kProductSeriesList
      .where((s) => s.id != 'GENERIC')
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final items = targets;

    return Scaffold(
      appBar: AppBar(
        title: const Text('选择要升级的系列'),
        centerTitle: true,
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: items.length + 1,
        separatorBuilder: (context, index) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          if (index == 0) {
            return Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 18, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '通用系列可用于所有产品系列：请选择本次要升级的系列，'
                      '再从坚果云对应目录（Batch-OTA/bin/<系列>/）选用固件。',
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                    ),
                  ),
                ],
              ),
            );
          }
          final s = items[index - 1];
          final hint = s.id == 'A4'
              ? '${s.description}\n下一步再选型号（A4 / A4 Pro / A4 Plus / R4-6 / D1）'
              : s.description;
          return Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: cs.outlineVariant),
            ),
            child: ListTile(
              leading: Icon(Icons.memory, color: cs.primary),
              title: Text(
                s.displayName,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(hint),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pop(s),
            ),
          );
        },
      ),
    );
  }
}

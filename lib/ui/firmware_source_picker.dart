import 'package:flutter/material.dart';

import '../series/product_series.dart';
import '../util/cloud_firmware.dart';
import 'cloud_firmware_page.dart';
import 'cloud_series_select_page.dart';
import 'firmware_picker.dart';

enum _FirmwareSource { local, cloud }

/// 统一固件选择入口（各系列首页共用）。
///
/// 点「选择」先选来源：
/// - **本地固件**：沿用原流程（系统文件选择器选 `.bin` → 二次确认）；
/// - **云端固件**：跳云端固件列表（坚果云 `Batch-OTA/bin/<系列>/`），
///   自营SN码系列先选型号（A4 / A4 Pro / A4 Plus / R4-6 / D1），
///   选中后下载到本机缓存（文件名去掉 `##注释`）并直接选用。
///   通用系列可用于所有系列：先在界面里选目标系列，再进对应目录
///   （没有 `GENERIC/` 目录）。
///
/// 返回 null 表示用户放弃。
Future<PickedFirmware?> pickFirmware(
  BuildContext context, {
  required ProductSeries series,
}) async {
  final source = await showModalBottomSheet<_FirmwareSource>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('选择固件来源', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.folder_open),
              title: const Text('本地固件'),
              subtitle: const Text('从手机文件里选择 .bin 文件'),
              onTap: () => Navigator.of(ctx).pop(_FirmwareSource.local),
            ),
            ListTile(
              leading: const Icon(Icons.cloud_outlined),
              title: const Text('云端固件'),
              subtitle: Text(
                series.workKind == SeriesWorkKind.generic
                    ? '从坚果云固件库（Batch-OTA/bin）选系列并下载'
                    : '从坚果云固件库（Batch-OTA/bin）下载并选用',
              ),
              onTap: () => Navigator.of(ctx).pop(_FirmwareSource.cloud),
            ),
          ],
        ),
      ),
    ),
  );
  if (source == null || !context.mounted) return null;

  if (source == _FirmwareSource.local) {
    return pickFirmwareWithConfirm(context);
  }

  // 通用系列可用于所有系列：先选目标系列（自营系列随后再选型号）。
  var targetSeries = series;
  if (series.workKind == SeriesWorkKind.generic) {
    final chosen = await Navigator.of(context).push<ProductSeries>(
      MaterialPageRoute(builder: (_) => const CloudSeriesSelectPage()),
    );
    if (chosen == null || !context.mounted) return null;
    targetSeries = chosen;
  }

  // 云端：自营SN码系列先选型号子目录
  CloudFirmwareModel? model;
  if (CloudFirmwareLibrary.needsModelChoice(targetSeries)) {
    model = await showDialog<CloudFirmwareModel>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('选择${targetSeries.displayName}的型号'),
        children: [
          for (final m in CloudFirmwareLibrary.ownBrandModels)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(m),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(m.label),
              ),
            ),
        ],
      ),
    );
    if (model == null || !context.mounted) return null;
  }

  return Navigator.of(context).push<PickedFirmware>(
    MaterialPageRoute(
      builder: (_) => CloudFirmwarePage(series: targetSeries, model: model),
    ),
  );
}

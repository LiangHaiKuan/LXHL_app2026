import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../common/common_services.dart';
import '../common/webdav/dav_models.dart';
import '../series/product_series.dart';

/// 自营SN码系列在云盘 `bin/zi_ying_SN_ma_xi_lie/` 下的型号子目录。
///
/// 目录名不带空格（见 docs/项目-固件bin坚果云盘管理规范.md §2.2）。
class CloudFirmwareModel {
  const CloudFirmwareModel({required this.label, required this.dirName});

  /// 界面显示名（如 `A4 Pro`）。
  final String label;

  /// 云盘子目录名（如 `A4Pro`）与对应的云端文件名前缀。
  final String dirName;
}

/// 文件名拆分结果：`a.bin##修复了死机` → 原名 `a.bin` + 注释 `修复了死机`。
class ParsedFirmwareName {
  const ParsedFirmwareName({required this.originalName, required this.note});

  final String originalName;
  final String note;
}

/// 云端固件列表里的一个 `.bin`（来自坚果云 `Batch-OTA/bin/...`，只读）。
class CloudFirmwareFile {
  const CloudFirmwareFile({
    required this.fileName,
    required this.originalName,
    required this.note,
    required this.remotePath,
    required this.archived,
    this.size,
    this.lastModified,
  });

  /// 云端完整文件名（含 `##用途注释`）。
  final String fileName;

  /// 去掉 `##用途注释` 后的原发布名，下载保存与记录 CSV 都用它。
  final String originalName;

  /// 用途注释（可为空）。
  final String note;

  /// 相对坚果云总目录 `LXHL_app_data/` 的完整路径。
  final String remotePath;

  /// 是否来自 `holiday/` 归档目录。
  final bool archived;

  final int? size;
  final String? lastModified;

  /// 界面展示用：没有注释时显示「无说明」。
  String get displayNote => note.isEmpty ? '无说明' : note;
}

/// 坚果云固件库（`Batch-OTA/bin/`）只读访问。
///
/// 只做两件事：列目录（PROPFIND）和下载（GET 落盘到本机缓存）；
/// 不写、不删、不移动云端任何文件（规范 §6.5）。
class CloudFirmwareLibrary {
  const CloudFirmwareLibrary._();

  /// 自营SN码系列的拼音容器目录名。
  static const String ownBrandContainer = 'zi_ying_SN_ma_xi_lie';

  /// 自营系列可选的型号子目录（顺序即界面顺序）。
  static const List<CloudFirmwareModel> ownBrandModels = [
    CloudFirmwareModel(label: 'A4', dirName: 'A4'),
    CloudFirmwareModel(label: 'A4 Pro', dirName: 'A4Pro'),
    CloudFirmwareModel(label: 'A4 Plus', dirName: 'A4Plus'),
    CloudFirmwareModel(label: 'R4-6', dirName: 'R4-6'),
    CloudFirmwareModel(label: 'D1', dirName: 'D1'),
  ];

  /// 是否需要先选型号（只有自营SN码系列是多型号容器）。
  static bool needsModelChoice(ProductSeries series) => series.id == 'A4';

  /// 该系列放 `.bin` 的叶子目录（相对 `LXHL_app_data/`）。
  static String leafDir(ProductSeries series, {CloudFirmwareModel? model}) {
    final appCode = CommonServices.instance.config.appCode;
    final binRoot = '$appCode/bin';
    switch (series.id) {
      case 'A4':
        final dir = model?.dirName ?? ownBrandModels.first.dirName;
        return '$binRoot/$ownBrandContainer/$dir';
      case 'R4_7':
        return '$binRoot/R4-7';
      case 'R4_5':
        return '$binRoot/R4-5';
      case 'GENERIC':
        // 通用系列没有自己的固件目录：可用于所有系列，需先选目标系列
        // （云端不再保留 `Batch-OTA/bin/GENERIC/`）。
        throw StateError('通用系列没有独立的 bin 目录，请先选择固件所属系列');
      default:
        // T11 / C3 / T15：系列 id 即目录名
        return '$binRoot/${series.id}';
    }
  }

  /// 该系列的历史固件目录（`holiday/`）。
  static String holidayDir(ProductSeries series, {CloudFirmwareModel? model}) =>
      '${leafDir(series, model: model)}/holiday';

  /// 拆分云端固件文件名（规范 §3 / §6.3）。
  ///
  /// - 以第一个 `##` 为界：左边原发布名、右边用途注释；
  /// - 原发布名必须以 `.bin` 结尾（大小写不敏感），否则不认；
  /// - 没有 `##` 也允许，注释为空。
  static ParsedFirmwareName? parseFirmwareName(String fileName) {
    final idx = fileName.indexOf('##');
    final original = (idx >= 0 ? fileName.substring(0, idx) : fileName).trim();
    if (!original.toLowerCase().endsWith('.bin')) return null;
    final note = idx >= 0 ? fileName.substring(idx + 2).trim() : '';
    return ParsedFirmwareName(originalName: original, note: note);
  }

  /// 列出某系列（自营需带型号）的固件。
  ///
  /// [archived] = false 读叶子目录本身（当前固件）；
  /// [archived] = true 读叶子目录下的 `holiday/`（历史归档固件）。
  /// 目录不存在（404）或没有 `.bin` 时返回空列表。
  static Future<List<CloudFirmwareFile>> list(
    ProductSeries series, {
    CloudFirmwareModel? model,
    bool archived = false,
  }) async {
    final leaf = leafDir(series, model: model);
    final dir = archived ? '$leaf/holiday' : leaf;
    final dav = CommonServices.instance.dav;

    List<DavEntry> entries;
    try {
      entries = await dav.propfind(dir, depth: 1);
    } on DavException catch (e) {
      if (e.statusCode == 404) return const <CloudFirmwareFile>[];
      rethrow;
    }

    final files = <CloudFirmwareFile>[];
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      final parsed = parseFirmwareName(entry.name);
      if (parsed == null) continue;
      files.add(CloudFirmwareFile(
        fileName: entry.name,
        originalName: parsed.originalName,
        note: parsed.note,
        remotePath: '$dir/${entry.name}',
        archived: archived,
        size: entry.size,
        lastModified: entry.lastModified,
      ));
    }

    // 新上传 / 新版本排前面；没有修改时间时按固件名排序。
    files.sort((a, b) {
      final at = _tryHttpDate(a.lastModified);
      final bt = _tryHttpDate(b.lastModified);
      if (at != null && bt != null && at != bt) return bt.compareTo(at);
      return a.originalName
          .toLowerCase()
          .compareTo(b.originalName.toLowerCase());
    });
    return files;
  }

  /// 下载到本机缓存（文件名用去掉 `##注释` 的原名），返回本地文件。
  ///
  /// 缓存路径按云端目录分层，避免不同系列 / 型号同名固件互相覆盖。
  static Future<File> downloadToCache(
    CloudFirmwareFile fw, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final supportDir = await getApplicationSupportDirectory();
    final dirSegments = fw.remotePath.split('/')..removeLast();
    final safeName = fw.originalName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final localPath =
        '${supportDir.path}/cloud_firmware/${dirSegments.join('/')}/$safeName';
    await CommonServices.instance.dav.downloadToFile(
      fw.remotePath,
      localPath,
      onProgress: onProgress,
    );
    return File(localPath);
  }

  static DateTime? _tryHttpDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return HttpDate.parse(raw);
    } catch (_) {
      return null;
    }
  }
}

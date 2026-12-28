import 'package:flutter/services.dart' show rootBundle;

import 'sm_file_parser.dart';

/// 内置默认批次表格（随 APK 打包，无需用户手动选文件）。
///
/// 文件来自桌面 `C3-4G工牌SN编码（7980pcs）20261222.csv`（B 列为 SN），
/// 打包在 `assets/batch/default_batch_sn.csv`；页面进入时自动加载，
/// 用户仍可点「重新选择文件」改选其它表格。
class DefaultBatchTable {
  DefaultBatchTable._();

  /// APK 内置资源路径。
  static const String assetPath = 'assets/batch/default_batch_sn.csv';

  /// 页面上显示的文件名（与来源文件一致）。
  static const String fileName = 'C3-4G工牌SN编码（7980pcs）20261222.csv';

  /// 默认 SM 码所在列（B 列）。
  static const String defaultColumn = 'B';

  /// 读取并解析内置批次表格。
  static Future<ParsedSmTable> load() async {
    final data = await rootBundle.load(assetPath);
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    return parseSmTableFile(fileName, bytes);
  }
}

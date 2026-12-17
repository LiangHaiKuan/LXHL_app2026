import 'dart:async';
import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:excel/excel.dart';

/// 批量 SM 码导入支持的文件（Excel .xlsx / CSV）解析结果。
class ParsedSmTable {
  const ParsedSmTable({required this.rows, required this.note});

  /// 表格的二维文本内容（保留原列序，含表头行）。
  final List<List<String>> rows;

  /// 来源说明：`CSV` 或 `工作表：Sheet1`。
  final String note;
}

/// 按文件名后缀解析 Excel（.xlsx）或 CSV。
///
/// - CSV 兼容 UTF-8（含 BOM）与 Windows 中文 ANSI（按字节兜底，SN 码为 ASCII 不受影响）；
/// - Excel 读第一张非空工作表；旧版 `.xls` 不支持，提示另存为 `.xlsx`/CSV。
ParsedSmTable parseSmTableFile(String fileName, List<int> bytes) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.csv')) {
    return ParsedSmTable(rows: _parseCsv(bytes), note: 'CSV');
  }
  if (lower.endsWith('.xlsx')) {
    return _parseXlsx(bytes);
  }
  if (lower.endsWith('.xls')) {
    throw const FormatException('暂不支持旧版 .xls，请在 Excel 里另存为 .xlsx 或 CSV 后再导入');
  }
  throw const FormatException('只支持 .xlsx / .csv 表格');
}

List<List<String>> _parseCsv(List<int> bytes) {
  var data = bytes;
  var text = '';
  if (data.length >= 3 &&
      data[0] == 0xEF &&
      data[1] == 0xBB &&
      data[2] == 0xBF) {
    text = utf8.decode(data.sublist(3), allowMalformed: true);
  } else {
    try {
      text = utf8.decode(data);
    } on FormatException {
      text = latin1.decode(data);
    }
  }
  text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final raw = CsvToListConverter(shouldParseNumbers: false, eol: '\n')
      .convert(text);
  final rows = <List<String>>[];
  for (final row in raw) {
    rows.add([
      for (final cell in row) (cell ?? '').toString().trim(),
    ]);
  }
  return rows;
}

ParsedSmTable _parseXlsx(List<int> bytes) {
  final Excel excel;
  try {
    excel = Excel.decodeBytes(bytes);
  } catch (e) {
    throw FormatException('Excel 文件解析失败（请确认是 .xlsx）：$e');
  }
  final tables = excel.tables;
  if (tables.isEmpty) {
    throw const FormatException('Excel 文件里没有工作表');
  }
  Sheet? picked;
  var pickedName = '';
  for (final entry in tables.entries) {
    if (entry.value.rows.isNotEmpty) {
      picked = entry.value;
      pickedName = entry.key;
      break;
    }
  }
  final sheet = picked;
  if (sheet == null) {
    throw const FormatException('Excel 工作表里没有任何内容');
  }
  final rows = <List<String>>[];
  for (final row in sheet.rows) {
    rows.add([
      for (final cell in row) _cellText(cell?.value),
    ]);
  }
  return ParsedSmTable(rows: rows, note: '工作表：$pickedName');
}

/// 单元格取值兼容：文本 / 数字 / 布尔 / 公式等，不依赖具体 CellValue 子类。
String _cellText(dynamic cellValue) {
  if (cellValue == null) return '';
  try {
    final inner = cellValue.value;
    if (inner == null) return '';
    if (inner is double && inner == inner.roundToDouble()) {
      return inner.toInt().toString().trim();
    }
    return inner.toString().trim();
  } catch (_) {
    return cellValue.toString().trim();
  }
}

/// 把列号写法转成 0 基下标：`A`→0、`B`→1、`AA`→26；也接受 `1`→0、`2`→1。
/// 无法识别返回 null。
int? parseColumnRef(String raw) {
  var s = raw.trim().toUpperCase().replaceAll('列', '');
  if (s.isEmpty) return null;
  if (RegExp(r'^\d+$').hasMatch(s)) {
    final n = int.tryParse(s);
    if (n == null || n < 1 || n > 500) return null;
    return n - 1;
  }
  if (!RegExp(r'^[A-Z]{1,3}$').hasMatch(s)) return null;
  var index = 0;
  for (final code in s.codeUnits) {
    index = index * 26 + (code - 64);
  }
  return index - 1;
}

/// 表头/占位词：选中 SM 码列时自动跳过，不算进 SM 码列表。
const _headerWords = <String>{
  'sm码',
  'sm',
  'sn',
  'sn码',
  '序列号',
  '设备sn',
  '设备码',
  '条码',
  '编号',
  '序号',
  '条码号',
  '设备号',
  '设备编号',
  'imei',
  'iccid',
};

/// 从表格里按列提取 SM 码：去空白、跳过表头/空行、保序去重。
List<String> extractSmCodes(List<List<String>> rows, int columnIndex) {
  if (columnIndex < 0) return const [];
  final seen = <String>{};
  final out = <String>[];
  for (final row in rows) {
    if (columnIndex >= row.length) continue;
    final value = row[columnIndex].trim();
    if (value.isEmpty) continue;
    if (_headerWords.contains(value.toLowerCase())) continue;
    if (seen.add(value)) out.add(value);
  }
  return out;
}

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'csv_upload_models.dart';

/// 本地「CSV 上传记录表」（CSV 文件，持久化在 App 文档目录）。
///
/// 列：`local_path,size_bytes,modified_ms,status,remote_path,error,updated_at`。
/// 作用：记录哪些本地 CSV 已上传、哪些未传/失败，保证重启后不重复传、不遗漏。
class CsvUploadLedger {
  CsvUploadLedger._(this.file);

  final File file;

  static const List<String> header = [
    'local_path',
    'size_bytes',
    'modified_ms',
    'status',
    'remote_path',
    'error',
    'updated_at',
  ];

  static Future<CsvUploadLedger> open() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/common/csv_upload');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return CsvUploadLedger._(File('${dir.path}/ledger.csv'));
  }

  Future<Map<String, CsvUploadRecord>> load() async {
    final records = <String, CsvUploadRecord>{};
    if (!await file.exists()) return records;
    List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      return records;
    }
    var text = utf8.decode(bytes, allowMalformed: true);
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    final lines = const LineSplitter().convert(text);
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trimRight();
      if (line.trim().isEmpty) continue;
      if (i == 0 && line.startsWith('local_path,')) continue;
      final fields = _parseLine(line);
      if (fields.length < 7) continue;
      final localPath = fields[0];
      if (localPath.isEmpty) continue;
      records[localPath] = CsvUploadRecord(
        localPath: localPath,
        sizeBytes: int.tryParse(fields[1]) ?? 0,
        modifiedMillis: int.tryParse(fields[2]) ?? 0,
        status: parseCsvUploadStatus(fields[3]),
        remotePath: fields[4],
        error: fields[5],
        updatedAt: fields[6],
      );
    }
    return records;
  }

  Future<void> save(Map<String, CsvUploadRecord> records) async {
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    final keys = records.keys.toList()..sort();
    final out = StringBuffer('\uFEFF${header.join(',')}\n');
    for (final key in keys) {
      final r = records[key]!;
      out.writeln([
        r.localPath,
        '${r.sizeBytes}',
        '${r.modifiedMillis}',
        r.status.wireName,
        r.remotePath,
        r.error,
        r.updatedAt,
      ].map(_escape).join(','));
    }
    await file.writeAsString(out.toString(), flush: true);
  }

  static String _escape(String value) {
    // 记录表按行解析：字段内换行统一压成空格，逗号/引号按 CSV 规则转义。
    final v = value.replaceAll(RegExp(r'[\r\n]+'), ' ');
    if (v.contains(',') || v.contains('"')) {
      return '"${v.replaceAll('"', '""')}"';
    }
    return v;
  }

  static List<String> _parseLine(String line) {
    final out = <String>[];
    final cur = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (inQuotes) {
        if (c == '"') {
          if (i + 1 < line.length && line[i + 1] == '"') {
            cur.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cur.write(c);
        }
      } else {
        if (c == '"') {
          inQuotes = true;
        } else if (c == ',') {
          out.add(cur.toString());
          cur.clear();
        } else {
          cur.write(c);
        }
      }
    }
    out.add(cur.toString());
    return out;
  }
}

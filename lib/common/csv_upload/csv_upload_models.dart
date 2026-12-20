/// CSV 表格自动上传库的数据模型。
library;

/// 单个 CSV 文件的上传状态。
enum CsvUploadStatus { pending, uploaded, failed }

extension CsvUploadStatusX on CsvUploadStatus {
  String get wireName {
    switch (this) {
      case CsvUploadStatus.pending:
        return 'pending';
      case CsvUploadStatus.uploaded:
        return 'uploaded';
      case CsvUploadStatus.failed:
        return 'failed';
    }
  }
}

CsvUploadStatus parseCsvUploadStatus(String value) {
  switch (value.trim().toLowerCase()) {
    case 'uploaded':
    case 'done':
    case 'success':
      return CsvUploadStatus.uploaded;
    case 'failed':
    case 'error':
      return CsvUploadStatus.failed;
    case 'pending':
    default:
      return CsvUploadStatus.pending;
  }
}

/// 上传记录表中的一行：记录某个本地 CSV 是否已上传、传到哪、失败原因。
class CsvUploadRecord {
  const CsvUploadRecord({
    required this.localPath,
    required this.sizeBytes,
    required this.modifiedMillis,
    required this.status,
    required this.updatedAt,
    this.remotePath = '',
    this.error = '',
  });

  /// 本地绝对路径（唯一键）。
  final String localPath;

  /// 扫描时的文件大小，用于判断本地文件是否变化。
  final int sizeBytes;

  /// 扫描时的修改时间（毫秒时间戳），用于判断本地文件是否变化。
  final int modifiedMillis;

  final CsvUploadStatus status;

  /// 成功上传后的云端相对路径（相对 `LXHL_app_data/`）。
  final String remotePath;

  /// 最近一次失败原因（成功后清空）。
  final String error;

  /// 最近一次状态更新时间（ISO 8601）。
  final String updatedAt;

  CsvUploadRecord copyWith({
    int? sizeBytes,
    int? modifiedMillis,
    CsvUploadStatus? status,
    String? remotePath,
    String? error,
    String? updatedAt,
  }) {
    return CsvUploadRecord(
      localPath: localPath,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      modifiedMillis: modifiedMillis ?? this.modifiedMillis,
      status: status ?? this.status,
      remotePath: remotePath ?? this.remotePath,
      error: error ?? this.error,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// 一次扫描/上传任务的汇总结果。
class CsvUploadScanResult {
  const CsvUploadScanResult({
    required this.startedAt,
    required this.scanned,
    required this.uploaded,
    required this.failed,
    required this.skipped,
    this.errors = const [],
  });

  final DateTime startedAt;
  final int scanned;
  final int uploaded;
  final int failed;
  final int skipped;
  final List<String> errors;

  bool get hasErrors => errors.isNotEmpty;

  static CsvUploadScanResult empty(DateTime at) {
    return CsvUploadScanResult(
      startedAt: at,
      scanned: 0,
      uploaded: 0,
      failed: 0,
      skipped: 0,
    );
  }
}

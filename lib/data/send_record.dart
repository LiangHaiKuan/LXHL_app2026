/// ═══════════════════════════════════════════════════════════════════
/// 批量下发指令的数据记录模型 + CSV 表结构（版本化）
///
/// 一轮 = 点一次「开始批量下发」= 一张表。
/// CSV 文件统一走通用基础模块 `CsvFormat`（架构文档 §6.5，schema=2）：
///   第 1 行：`#meta,schema=2,app=...,app_version=...,device=...,phone_model=...,created=...,timezone=...`
///   第 2 行：列标题（中文）
///   第 3 行起：一台设备一行。
///
/// **列顺序一旦发布就不要改**；要调整时新增一个 [SendRecordSchema] 版本，
/// 并把 [SendRecordSchema.current] 指过去（历史记录仍可按老版本导出）。
/// ═══════════════════════════════════════════════════════════════════
library;

import 'command_plan.dart';

/// 一列的定义（标题 + 表格宽度 + 取值函数）。
class SendColumnDef {
  const SendColumnDef({
    required this.key,
    required this.label,
    required this.width,
    required this.value,
  });

  /// 稳定键名。
  final String key;

  /// 中文列名（CSV 第 2 行 / 表头）。
  final String label;

  /// 表格列宽（逻辑像素）。
  final double width;

  /// 从记录中取该列的展示值。
  final String Function(SendRecord) value;
}

/// 单台设备的一条记录。
class SendRecord {
  SendRecord({
    required this.target,
    required this.success,
    required this.reason,
    required this.sentCount,
    required this.totalCount,
    required this.timeText,
    required this.durationMs,
    this.replyHex = '',
    this.mac = '',
    List<CmdStep>? steps,
  }) : steps = steps ?? <CmdStep>[];

  /// 设备标识（SM 码 / 蓝牙名 / MAC，与扫码输入一致）。
  final String target;
  final bool success;

  /// 失败原因（成功时为空）。
  final String reason;

  /// 成功下发的指令条数。
  final int sentCount;

  /// 本轮总指令条数。
  final int totalCount;

  /// 完成时间（本地时间字符串）。
  final String timeText;
  final int durationMs;

  /// 最后一条非空回包（HEX，便于复检）。
  final String replyHex;

  /// 实际连接的 MAC（BLE 层地址）。
  final String mac;

  /// 每条指令的「发了什么 / 收到什么 / 是否通过」，顺序即下发顺序。
  final List<CmdStep> steps;

  /// 指令明细的可读文本（表格 + CSV 共用）。
  String get stepsText => stepsToText(steps);

  String get resultText => success ? '成功' : '失败';

  Map<String, dynamic> toJson() => {
        'target': target,
        'success': success,
        'reason': reason,
        'sentCount': sentCount,
        'totalCount': totalCount,
        'timeText': timeText,
        'durationMs': durationMs,
        'replyHex': replyHex,
        'mac': mac,
        'steps': steps.map((s) => s.toJson()).toList(),
      };

  static SendRecord fromJson(Map<String, dynamic> j) => SendRecord(
        target: (j['target'] ?? '').toString(),
        success: j['success'] == true,
        reason: (j['reason'] ?? '').toString(),
        sentCount: (j['sentCount'] as num?)?.toInt() ?? 0,
        totalCount: (j['totalCount'] as num?)?.toInt() ?? 0,
        timeText: (j['timeText'] ?? '').toString(),
        durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
        replyHex: (j['replyHex'] ?? '').toString(),
        mac: (j['mac'] ?? '').toString(),
        steps: ((j['steps'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => CmdStep.fromJson(e.cast<String, dynamic>()))
            .toList(),
      );
}

/// 一轮下发 = 一张表。
class SendRound {
  SendRound({
    required this.id,
    required this.createdAt,
    required this.title,
    List<SendRecord>? records,
  }) : records = records ?? <SendRecord>[];

  /// 唯一 id（用开始时间戳生成）。
  final String id;
  final String createdAt;

  /// 本轮配置摘要（表标题 / CSV 第 1 行第 3 列）。
  final String title;
  final List<SendRecord> records;

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAt': createdAt,
        'title': title,
        'records': records.map((r) => r.toJson()).toList(),
      };

  static SendRound fromJson(Map<String, dynamic> j) => SendRound(
        id: (j['id'] ?? '').toString(),
        createdAt: (j['createdAt'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        records: ((j['records'] as List?) ?? const [])
            .map((e) => SendRecord.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
      );
}

/// CSV 表结构定义（版本化）。
class SendRecordSchema {
  const SendRecordSchema({required this.id, required this.columns});

  /// 版本标识（写入本地 records.json 的 `schema` 字段，例如 `BLSEND-V2`）。
  final String id;
  final List<SendColumnDef> columns;

  static SendRecordSchema get current => v2;

  /// v1：目标 / 结果 / 失败原因 / 指令数 / 耗时 / 完成时间 / 回包 / MAC。
  /// **老版本，只读兼容**（历史表按它导出）。
  static final SendRecordSchema v1 = SendRecordSchema(
    id: 'BLSEND-V1',
    columns: [
      SendColumnDef(
        key: 'target',
        label: '设备标识',
        width: 170,
        value: (r) => r.target,
      ),
      SendColumnDef(
        key: 'result',
        label: '结果',
        width: 70,
        value: (r) => r.resultText,
      ),
      SendColumnDef(
        key: 'reason',
        label: '失败原因',
        width: 260,
        value: (r) => r.reason,
      ),
      SendColumnDef(
        key: 'cmds',
        label: '指令(成功/总)',
        width: 100,
        value: (r) => '${r.sentCount}/${r.totalCount}',
      ),
      SendColumnDef(
        key: 'duration',
        label: '耗时(s)',
        width: 80,
        value: (r) => (r.durationMs / 1000).toStringAsFixed(1),
      ),
      SendColumnDef(
        key: 'time',
        label: '完成时间',
        width: 150,
        value: (r) => r.timeText,
      ),
      SendColumnDef(
        key: 'reply',
        label: '回包HEX',
        width: 260,
        value: (r) => r.replyHex,
      ),
      SendColumnDef(
        key: 'mac',
        label: 'MAC',
        width: 140,
        value: (r) => r.mac,
      ),
    ],
  );

  /// v2：v1 + 「指令明细」列（每条指令发了什么、收到什么、是否通过）。
  static final SendRecordSchema v2 = SendRecordSchema(
    id: 'BLSEND-V2',
    columns: [
      SendColumnDef(
        key: 'target',
        label: '设备标识',
        width: 170,
        value: (r) => r.target,
      ),
      SendColumnDef(
        key: 'result',
        label: '结果',
        width: 70,
        value: (r) => r.resultText,
      ),
      SendColumnDef(
        key: 'reason',
        label: '失败原因',
        width: 240,
        value: (r) => r.reason,
      ),
      SendColumnDef(
        key: 'cmds',
        label: '指令(成功/总)',
        width: 100,
        value: (r) => '${r.sentCount}/${r.totalCount}',
      ),
      SendColumnDef(
        key: 'steps',
        label: '指令明细(发→收)',
        width: 420,
        value: (r) => r.stepsText,
      ),
      SendColumnDef(
        key: 'duration',
        label: '耗时(s)',
        width: 80,
        value: (r) => (r.durationMs / 1000).toStringAsFixed(1),
      ),
      SendColumnDef(
        key: 'time',
        label: '完成时间',
        width: 150,
        value: (r) => r.timeText,
      ),
      SendColumnDef(
        key: 'mac',
        label: 'MAC',
        width: 140,
        value: (r) => r.mac,
      ),
    ],
  );

  /// 第 1 行（表头）：列标题。
  List<String> get titleRow => columns.map((c) => c.label).toList();

  /// 单条记录 → 数据行。
  List<String> rowOf(SendRecord record) =>
      columns.map((c) => c.value(record)).toList();

  /// 整表转成二维表（第 1 行表头，其余数据行）。
  ///
  /// 交给 `CsvFormat.build(table: ..., meta: ...)` 拼 `#meta` 行 + 表头 + 数据；
  /// 本类不再自己拼 CSV 文本（旧的 `BLSEND-V2,,标题` 写法已废弃）。
  List<List<dynamic>> tableOf(List<SendRecord> records) => [
        titleRow,
        for (final r in records) rowOf(r),
      ];
}

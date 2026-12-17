import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/batch_command_runner.dart';

/// 整批设备指令下发的「下发记录」表格。
///
/// 列宽固定、整体横向滚动；行数多时容器内纵向滚动（最多显示 8 行高），
/// 可容纳 1 万台设备的记录而不卡顿。
class BatchCommandTable extends StatelessWidget {
  const BatchCommandTable({super.key, required this.entries});

  final List<BatchCommandEntry> entries;

  static const double _wIdx = 40;
  static const double _wSn = 168;
  static const double _wDevNo = 78;
  static const double _wTenant = 50;
  static const double _wDeviceId = 68;
  static const double _wHbTime = 142;
  static const double _wAge = 68;
  static const double _wRecord = 64;
  static const double _wAction = 136;
  static const double _wResult = 132;
  static const double _wMsg = 196;
  static const double _wSentAt = 142;
  static const double _wPlatform = 96;

  static const double totalWidth = _wIdx +
      _wSn +
      _wDevNo +
      _wTenant +
      _wDeviceId +
      _wHbTime +
      _wAge +
      _wRecord +
      _wAction +
      _wResult +
      _wMsg +
      _wSentAt +
      _wPlatform;

  static const double _headerHeight = 34;
  static const double _rowHeight = 40;
  static const int _maxVisibleRows = 8;

  static const TextStyle _headStyle = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.bold,
    color: Colors.black87,
  );
  static const TextStyle _cellStyle = TextStyle(
    fontSize: 11.5,
    color: Colors.black87,
  );

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return const Text(
        '暂无下发记录（导入 SM 码且台账里查到的目标设备会出现在这里）。',
        style: TextStyle(fontSize: 12, color: Colors.grey),
      );
    }
    final visibleRows = math.min(entries.length, _maxVisibleRows);
    final height = _headerHeight + visibleRows * _rowHeight + 2;
    return Container(
      height: height,
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(6),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: totalWidth,
          height: height,
          child: Column(
            children: [
              Container(
                height: _headerHeight,
                color: const Color(0xFFE8EEF7),
                child: Row(
                  children: const [
                    _HeadCell('序号', _wIdx),
                    _HeadCell('SM码', _wSn),
                    _HeadCell('设备编号', _wDevNo),
                    _HeadCell('租户', _wTenant),
                    _HeadCell('deviceId', _wDeviceId),
                    _HeadCell('最近心跳时间', _wHbTime),
                    _HeadCell('心跳距今(s)', _wAge),
                    _HeadCell('录音状态', _wRecord),
                    _HeadCell('下发指令', _wAction),
                    _HeadCell('下发结果', _wResult),
                    _HeadCell('备注', _wMsg),
                    _HeadCell('下发时间', _wSentAt),
                    _HeadCell('平台', _wPlatform),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemExtent: _rowHeight,
                  itemCount: entries.length,
                  itemBuilder: (context, index) =>
                      _buildRow(index, entries[index]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRow(int index, BatchCommandEntry entry) {
    final Color resultColor = entry.ok
        ? const Color(0xFF2E7D32)
        : entry.attempted
            ? const Color(0xFFC62828)
            : const Color(0xFF757575);
    return Container(
      decoration: BoxDecoration(
        color: index.isEven ? Colors.white : const Color(0xFFF7F9FC),
        border: Border(
          bottom: BorderSide(color: Colors.grey.shade200),
        ),
      ),
      child: Row(
        children: [
          _BodyCell('${index + 1}', _wIdx),
          _BodyCell(entry.sn, _wSn),
          _BodyCell(entry.deviceNo, _wDevNo),
          _BodyCell('${entry.tenantId}', _wTenant),
          _BodyCell('${entry.deviceId}', _wDeviceId),
          _BodyCell(entry.lastHeartbeatTime, _wHbTime),
          _BodyCell('${entry.heartbeatAgeSeconds}', _wAge),
          _BodyCell(
            entry.recordStatus == 1 ? '录音中' : '未录音',
            _wRecord,
          ),
          _BodyCell(entry.commandLabel, _wAction),
          _BodyCell(
            entry.result,
            _wResult,
            color: resultColor,
            bold: true,
          ),
          _BodyCell(
            entry.message,
            _wMsg,
            color: entry.ok ? Colors.black54 : resultColor,
          ),
          _BodyCell(_ts(entry.sentAt), _wSentAt),
          _BodyCell(entry.platformName, _wPlatform),
        ],
      ),
    );
  }

  static String _ts(DateTime? t) {
    if (t == null) return '-';
    String p(int v, [int n = 2]) => v.toString().padLeft(n, '0');
    return '${t.year}-${p(t.month)}-${p(t.day)} '
        '${p(t.hour)}:${p(t.minute)}:${p(t.second)}';
  }
}

class _HeadCell extends StatelessWidget {
  const _HeadCell(this.text, this.width);

  final String text;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: BatchCommandTable._headStyle,
        ),
      ),
    );
  }
}

class _BodyCell extends StatelessWidget {
  const _BodyCell(
    this.text,
    this.width, {
    this.color,
    this.bold = false,
  });

  final String text;
  final double width;
  final Color? color;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BatchCommandTable._cellStyle.copyWith(
              color: color ?? Colors.black87,
              fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
      ),
    );
  }
}

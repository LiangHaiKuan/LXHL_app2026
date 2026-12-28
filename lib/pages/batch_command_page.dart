import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../data/api_client.dart';
import '../services/batch_command_runner.dart';
import '../services/csv_auto_export.dart';
import '../services/csv_export.dart';
import '../services/default_batch_table.dart';
import '../services/sm_file_parser.dart';
import '../widgets/batch_command_table.dart';
import '../widgets/section_card.dart';

/// 「整批设备指令下发」：
///
/// 1. 默认自动加载内置批次表格（SM 码默认 B 列，可改列号 / 重新选文件）；
/// 2. 选择批量指令（下发录音 / 结束录音 / 开机录音 / 开机不录音 / 关机 / 关机重启）；
/// 3. 按 SM 码批量核对台账，默认只对在线设备整批下发；
/// 4. 进度条 + 下发记录（横向滚动、CSV 导出）。
///
/// 1 万台约 1 分钟内完成：台账 200 条/页 4 并发读，指令 200 台/批 3 并发写，
/// 批量模式不逐台等待设备 ACK（逐台等会把时间拉长到几十分钟）。
class BatchCommandPage extends StatefulWidget {
  const BatchCommandPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<BatchCommandPage> createState() => _BatchCommandPageState();
}

class _BatchCommandPageState extends State<BatchCommandPage> {
  final TextEditingController _colCtl =
      TextEditingController(text: DefaultBatchTable.defaultColumn);

  List<List<String>> _rows = const [];
  String _fileName = '';
  String _tableNote = '';
  List<String> _sns = const [];
  String? _fileError;

  bool _importing = false;
  bool _running = false;
  bool _sharing = false;
  String _optionKey = 'start';
  bool _onlineOnly = true;
  BatchCommandRunner? _runner;
  BatchCommandProgress? _progress;
  List<BatchCommandEntry> _entries = [];
  BatchCommandResult? _result;
  String? _runError;

  BatchCommandOption get _selectedOption => batchCommandOptions.firstWhere(
        (o) => o.key == _optionKey,
        orElse: () => batchCommandOptions.first,
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadDefaultTable();
    });
  }

  @override
  void dispose() {
    _runner?.cancel();
    _colCtl.dispose();
    super.dispose();
  }

  /// 进入页面自动加载内置默认批次表格（SM 码默认 B 列），无需用户先选文件；
  /// 用户仍可点「重新选择文件」改选其它表格。
  Future<void> _loadDefaultTable() async {
    setState(() => _importing = true);
    try {
      final parsed = await DefaultBatchTable.load();
      if (!mounted) return;
      setState(() {
        _fileName = DefaultBatchTable.fileName;
        _tableNote = parsed.note;
        _rows = parsed.rows;
        _fileError = null;
        _result = null;
        _entries = [];
        _progress = null;
        _runError = null;
        _colCtl.text = DefaultBatchTable.defaultColumn;
        _reparse();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _fileError = '默认批次表格加载失败：$e（可点上方按钮手动选择文件）');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  /// 根据当前列号从已读取的表格数据中重新提取 SM 码。
  void _reparse() {
    if (_rows.isEmpty) {
      _sns = const [];
      return;
    }
    final col = parseColumnRef(_colCtl.text);
    if (col == null) {
      _sns = const [];
      _fileError = '列号填写不正确：请填 A / B / C（或 1 / 2 / 3）';
      return;
    }
    _sns = extractSmCodes(_rows, col);
    _fileError = null;
  }

  Future<void> _pickFile() async {
    if (_running || _importing) return;
    setState(() => _importing = true);
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'xls', 'csv'],
        withData: true,
      );
      final file = res?.files.single;
      if (file == null) return;
      var bytes = file.bytes;
      if (bytes == null) {
        final path = file.path;
        if (path == null || path.isEmpty) {
          throw const FormatException('没有读到文件内容，请重新选择文件');
        }
        bytes = await File(path).readAsBytes();
      }
      final parsed = parseSmTableFile(file.name, bytes);
      if (!mounted) return;
      final before = _colCtl.text;
      setState(() {
        _fileName = file.name;
        _tableNote = parsed.note;
        _rows = parsed.rows;
        _fileError = null;
        _result = null;
        _entries = [];
        _progress = null;
        _runError = null;
        _colCtl.text = before;
        _reparse();
      });
      if (_sns.isEmpty) {
        _toast('文件已读取，但当前列（${_colCtl.text.trim()}）没识别到 SM 码，可修改列号');
      } else {
        _toast('已导入 ${_sns.length} 个 SM 码');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _fileError = '$e');
      _toast('导入失败：$e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _start() async {
    if (_running) return;
    if (_sns.isEmpty) {
      _toast('请先导入 Excel/CSV 并确认识别到 SM 码');
      return;
    }
    FocusScope.of(context).unfocus();
    final option = _selectedOption;
    final runner = BatchCommandRunner(
      api: widget.api,
      option: option,
      onlineOnly: _onlineOnly,
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
      onEntries: (list) {
        if (mounted) setState(() => _entries = list);
      },
    );
    setState(() {
      _running = true;
      _runner = runner;
      _result = null;
      _runError = null;
      _entries = [];
      _progress = BatchCommandProgress(
        phase: BatchCommandPhase.reading,
        fraction: 0,
        message: '准备开始：读取设备台账…',
        imported: _sns.length,
      );
    });
    try {
      final result = await runner.run(_sns);
      if (!mounted) return;
      setState(() {
        _result = result;
        _entries = List<BatchCommandEntry>.of(result.entries);
        _running = false;
        _runner = null;
      });
      // 结果进入「整批指令下发记录」待导出容器（满 20 条或满 1 小时自动导出）。
      try {
        await CsvAutoExport.instance.addRows(
          CsvExport.businessBatchCommand,
          BatchCommandCsv.rows(result.entries),
        );
      } catch (e) {
        debugPrint('整批指令下发记录CSV待导出登记失败：$e');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _runError = '$e';
        _running = false;
        _runner = null;
      });
    }
  }

  void _stop() {
    if (!_running) return;
    _runner?.cancel();
    _toast('已请求停止：正在收尾，剩余未下发的设备不再操作');
  }

  Future<void> _exportCsv() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final files = await CsvAutoExport.instance.exportOfflineAll(
        CsvExport.businessBatchCommand,
        share: true,
      );
      if (!mounted) return;
      if (files.isEmpty) {
        _toast('没有可导出的记录');
      }
    } catch (e) {
      if (mounted) _toast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _progress;
    final result = _result;
    return Scaffold(
      appBar: AppBar(
        title: const Text('整批设备指令下发'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _buildImportCard(),
          _buildCommandCard(),
          _buildProgressCard(progress),
          _buildRecordsCard(result),
        ],
      ),
    );
  }

  Widget _buildImportCard() {
    final enabled = !_running && !_importing;
    final emptyColumn = _sns.isEmpty;
    return SectionCard(
      title: '批量SM码导入（Excel / CSV）',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.upload_file),
            label: Text(_fileName.isEmpty ? '选择 Excel / CSV 文件' : '重新选择文件'),
            onPressed: enabled ? _pickFile : null,
          ),
          if (_fileName.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '$_fileName${_tableNote.isEmpty ? '' : ' · $_tableNote'} · 共 ${_rows.length} 行',
              style: const TextStyle(fontSize: 12, color: Colors.black87),
            ),
          ],
          const SizedBox(height: 8),
          TextField(
            controller: _colCtl,
            enabled: !_running,
            decoration: const InputDecoration(
              labelText: 'SM码所在列（默认 B，可填 A / C 或 1 / 3）',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) => setState(_reparse),
          ),
          const SizedBox(height: 8),
          Text(
            _fileName.isEmpty
                ? '默认识别 B 列；SM 码在 A / C 列时改上面的列号即可。支持 .xlsx / .csv（.xls 请先另存为 .xlsx 或 CSV）。'
                : (emptyColumn
                    ? '当前列（${_colCtl.text.trim().isEmpty ? 'B' : _colCtl.text.trim()}）没识别到 SM 码，请检查列号是否正确。'
                    : '已识别 ${_sns.length} 个 SM 码：${_sns.take(4).join('、')}${_sns.length > 4 ? ' …' : ''}（自动跳过空行/表头并去重）'),
            style: TextStyle(
              fontSize: 12,
              color: _fileName.isNotEmpty && emptyColumn
                  ? Colors.red.shade700
                  : Colors.black54,
              height: 1.5,
            ),
          ),
          if (_fileError != null) ...[
            const SizedBox(height: 4),
            Text(
              _fileError!,
              style: const TextStyle(fontSize: 12, color: Colors.red),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCommandCard() {
    return SectionCard(
      title: '指令配置',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _optionKey,
            items: batchCommandOptions
                .map((o) => DropdownMenuItem(
                      value: o.key,
                      child: Text(o.label),
                    ))
                .toList(),
            onChanged: _running
                ? null
                : (v) => setState(() => _optionKey = v ?? 'start'),
            decoration: const InputDecoration(
              labelText: '批量下发指令',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('仅下发给在线设备', style: TextStyle(fontSize: 13)),
            subtitle: const Text(
              '最近 5 分钟内有心跳才算在线；关闭后台账查到的设备全部尝试下发（离线的会被平台判失败）',
              style: TextStyle(fontSize: 11),
            ),
            value: _onlineOnly,
            onChanged: _running
                ? null
                : (v) => setState(() => _onlineOnly = v),
          ),
          const SizedBox(height: 4),
          FilledButton.icon(
            onPressed: (_running || _sns.isEmpty) ? null : _start,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF1565C0),
              foregroundColor: Colors.white,
              disabledBackgroundColor: Colors.grey.shade300,
              disabledForegroundColor: Colors.white70,
              minimumSize: const Size(double.infinity, 56),
              textStyle: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            icon: Icon(
              _running ? Icons.hourglass_bottom : Icons.send_rounded,
            ),
            label: Text(_running ? '正在批量下发…' : '下发整批指令'),
          ),
          if (_running) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _stop,
              icon: const Icon(Icons.cancel_outlined),
              label: const Text('停止任务（未下发的设备不再操作）'),
            ),
          ],
          const SizedBox(height: 8),
          const Text(
            '流程：导入 SM 码 → 按租户批量读取设备台账（200 台/页）→ 核对目标设备 → '
            '按租户用 deviceIds 批量下发所选指令（200 台/批，3 并发）。\n'
            '1 万台约需 50 页台账 + 50 次下发请求，约 1 分钟内完成。'
            '批量模式以平台受理/指令回执为结果，不逐台等待设备 ACK；需要逐台等应答请用「一台设备指令下发」。',
            style: TextStyle(fontSize: 11, color: Colors.black54, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressCard(BatchCommandProgress? progress) {
    if (progress == null && !_running && _result == null) {
      return const SectionCard(
        title: '执行进度',
        child: Text(
          '点击「下发整批指令」后，这里显示进度条和各阶段统计。',
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
      );
    }
    final frac = (progress?.fraction ?? 0).clamp(0.0, 1.0).toDouble();
    return SectionCard(
      title: '执行进度',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: frac,
              minHeight: 10,
              backgroundColor: Colors.grey.shade200,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            progress?.message ?? '准备中…',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
              height: 1.5,
            ),
          ),
          if (_runError != null) ...[
            const SizedBox(height: 6),
            Text(
              '执行失败：$_runError',
              style: const TextStyle(fontSize: 12.5, color: Colors.red),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _statChip(
                '导入SM码',
                progress?.imported ?? _sns.length,
                const Color(0xFF1565C0),
              ),
              _statChip(
                '平台查到',
                progress?.found ?? 0,
                const Color(0xFF1565C0),
              ),
              _statChip(
                '目标设备',
                progress?.target ?? 0,
                const Color(0xFF00695C),
              ),
              _statChip(
                '已下发',
                progress?.sentOk ?? 0,
                const Color(0xFF2E7D32),
              ),
              _statChip(
                '失败/待核实',
                progress?.sentFail ?? 0,
                const Color(0xFFC62828),
              ),
              _statChip(
                '批次',
                progress?.batchesDone ?? 0,
                const Color(0xFF6A1B9A),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            '在线判定：最近 5 分钟内有心跳（与 PCB 测试 / 老化验收一致）；'
            '关闭「仅在线」时台账查到的设备全部下发。失败/待核实结果会尽量从指令回执里取回平台原因。',
            style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _statChip(String label, int value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        '$label $value',
        style: TextStyle(
          fontSize: 12,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildRecordsCard(BatchCommandResult? result) {
    final entries = _entries;
    return SectionCard(
      title: '下发记录（台账查到的目标设备）',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  entries.isEmpty
                      ? '暂无记录'
                      : '共 ${entries.length} 条${_running ? '（下发中，实时更新）' : ''}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: (_entries.isEmpty || _running || _sharing)
                    ? null
                    : _exportCsv,
                icon: const Icon(Icons.download, size: 18),
                label: Text(_sharing ? '导出中…' : '导出 CSV'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          BatchCommandTable(entries: entries),
          if (entries.isNotEmpty) ...[
            const SizedBox(height: 6),
            const Text(
              '表格可左右滑动查看全部列，行多时在表内上下滑动；导出 CSV 内容与表格一致。',
              style: TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
          if (result != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F8E9),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '本次汇总：导入 ${result.imported} 个 SM 码，平台查到 ${result.found} 台，'
                '目标 ${result.target} 台；'
                '已下发「${result.commandLabel}」${result.sentOk} 台，失败/待核实 ${result.sentFail} 台；'
                '耗时 ${(result.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} 秒。',
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.black87,
                  height: 1.5,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

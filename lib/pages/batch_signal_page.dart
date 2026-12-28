import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../data/api_client.dart';
import '../services/batch_signal.dart';
import '../services/csv_auto_export.dart';
import '../services/csv_export.dart';
import '../services/default_batch_table.dart';
import '../services/sm_file_parser.dart';
import '../widgets/batch_signal_views.dart';
import '../widgets/section_card.dart';

/// 「整批次信号查询」：默认自动加载内置批次表格（SM 码默认 B 列，可改列号 / 重新选文件），
/// 选时间范围（1h / 2h / 5h / 24h，默认 1h），一次看整批：
/// - 整体平均信号趋势 + 同步性（同涨同跌）+ 在线覆盖率；
/// - 最低值 & 明显落后大货的设备（分严重 / 中等）；
/// - 信号剧烈波动的设备；
/// - 基于设备侧症状的入网 / 基站压力预警（能看什么、看不了什么都会写清）。
///
/// 不逐台请求：心跳日志按租户 + 时间窗口整批分页拉取（200 条/页，4 并发 + 25ms 间隔），
/// 超过 600 页自动等间隔抽样，尽量 2~3 分钟内结束。
class BatchSignalPage extends StatefulWidget {
  const BatchSignalPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<BatchSignalPage> createState() => _BatchSignalPageState();
}

class _BatchSignalPageState extends State<BatchSignalPage> {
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
  SignalWindowOption _option = SignalWindowOption.defaults.first;
  bool _onlyOnline = true;
  BatchSignalRunner? _runner;
  BatchSignalProgress? _progress;
  BatchSignalResult? _result;
  String? _runError;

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
      _toast('请先导入 Excel / CSV 并确认识别到 SM 码');
      return;
    }
    FocusScope.of(context).unfocus();
    final runner = BatchSignalRunner(
      api: widget.api,
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
    );
    setState(() {
      _running = true;
      _runner = runner;
      _result = null;
      _runError = null;
      _progress = BatchSignalProgress(
        phase: BatchSignalPhase.ledger,
        fraction: 0,
        message: '准备开始：读取设备台账…',
        imported: _sns.length,
      );
    });
    try {
      final result = await runner.run(
        _sns,
        option: _option,
        onlyOnline: _onlyOnline,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _running = false;
        _runner = null;
      });
      // 结果进入「整批信号分析」待导出容器（满 20 条或满 1 小时自动导出）。
      try {
        await CsvAutoExport.instance.addRows(
          CsvExport.businessBatchSignal,
          BatchSignalCsv.rows(result),
        );
      } catch (e) {
        debugPrint('整批信号分析CSV待导出登记失败：$e');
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
    _toast('已请求停止查询');
  }

  Future<void> _exportCsv() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final files = await CsvAutoExport.instance.exportOfflineAll(
        CsvExport.businessBatchSignal,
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
        title: const Text('整批次信号查询'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _buildImportCard(),
          _buildQueryCard(),
          _buildProgressCard(progress),
          if (result != null) ...[
            _buildOverviewCard(result),
            _buildTrendCard(result),
            _buildOutlierCard(result),
            _buildVolatileCard(result),
          ],
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 导入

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
            label: Text(_fileName.isEmpty ? '选择批次表格（Excel / CSV）' : '重新选择文件'),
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
                ? '默认识别 B 列的 SM 码；SM 码在 A / C 列时改上面的列号即可。支持 .xlsx / .csv（.xls 请先另存为 .xlsx 或 CSV）。'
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

  // ------------------------------------------------------------ 查询设置

  Widget _buildQueryCard() {
    return SectionCard(
      title: '查询设置',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<int>(
            initialValue: _option.hours,
            items: [
              for (final o in SignalWindowOption.defaults)
                DropdownMenuItem(
                  value: o.hours,
                  child: Text('${o.label}（每格 ${o.bucketMinutes} 分钟）'),
                ),
            ],
            onChanged: _running
                ? null
                : (v) {
                    if (v == null) return;
                    setState(() {
                      _option = SignalWindowOption.defaults
                          .firstWhere((o) => o.hours == v);
                    });
                  },
            decoration: const InputDecoration(
              labelText: '时间范围（默认最近 1 小时）',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text(
              '只查询在线设备（默认开）',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            subtitle: const Text(
              '离线/关机设备不参与平均、中位数、落后/波动和覆盖率统计，也不在结果里显示；'
              '每个时间格只算有 002 心跳的设备，关机时段不补 0。',
              style: TextStyle(fontSize: 11.5, height: 1.5),
            ),
            value: _onlyOnline,
            onChanged: _running
                ? null
                : (v) => setState(() => _onlyOnline = v),
          ),
          const SizedBox(height: 6),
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
              _running ? Icons.hourglass_bottom : Icons.query_stats,
            ),
            label: Text(_running ? '正在查询整批信号…' : '查询所有信号情况'),
          ),
          if (_running) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _stop,
              icon: const Icon(Icons.cancel_outlined),
              label: const Text('停止查询'),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            '查询内容：整批每小时/每格的平均信号（看同步好还是同步坏）、最低值与明显落后大货的设备、'
            '剧烈波动设备、以及基于掉线/同步恶化的入网与基站压力预警。\n'
            '接口节流：台账每页 ${BatchSignalRunner.ledgerPageSize} 台（${BatchSignalRunner.ledgerConcurrency} 并发）；'
            '心跳按租户 + 时间窗口整批拉取，每页 ${BatchSignalRunner.heartbeatPageSize} 条（${BatchSignalRunner.heartbeatConcurrency} 并发 + '
            '${BatchSignalRunner.heartbeatGapMs}ms 间隔）；超过 ${BatchSignalRunner.maxHeartbeatPages} 页自动等间隔抽样，'
            '尽量 2~3 分钟内完成。',
            style: const TextStyle(fontSize: 11, color: Colors.black54, height: 1.5),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 进度

  Widget _buildProgressCard(BatchSignalProgress? progress) {
    if (progress == null && !_running && _result == null && _runError == null) {
      return const SectionCard(
        title: '查询进度',
        child: Text(
          '点击「查询所有信号情况」后，这里显示进度条、当前阶段和已取样本数。',
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
      );
    }
    final frac = (progress?.fraction ?? 0).clamp(0.0, 1.0).toDouble();
    final elapsed = progress?.elapsed ?? Duration.zero;
    return SectionCard(
      title: '查询进度',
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
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip('导入SM码', '${progress?.imported ?? _sns.length}', const Color(0xFF1565C0)),
              _chip('台账匹配', '${progress?.matched ?? 0}', const Color(0xFF1565C0)),
              _chip('已取002样本', '${progress?.samples ?? 0}', const Color(0xFF00695C)),
              _chip(
                '页数',
                '${progress?.pagesDone ?? 0}/${progress?.pagesTotal ?? 0}',
                const Color(0xFF6A1B9A),
              ),
              _chip('耗时', '${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)}s', Colors.blueGrey),
            ],
          ),
          if (_runError != null) ...[
            const SizedBox(height: 8),
            Text(
              '查询失败：$_runError',
              style: const TextStyle(fontSize: 12.5, color: Colors.red),
            ),
          ],
        ],
      ),
    );
  }

  Widget _chip(String label, String value, Color color) {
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

  // ------------------------------------------------------------ 结果：概览

  Widget _buildOverviewCard(BatchSignalResult r) {
    final severe = r.outliers
        .where((d) => d.outlierLevel == OutlierLevel.severe)
        .length;
    final medium = r.outliers.length - severe;
    final high = r.volatileDevices
        .where((d) => d.volatility == VolatilityLevel.high)
        .length;
    final mediumVol = r.volatileDevices.length - high;
    final Color verdictColor = switch (r.networkLevel) {
      'risk' => const Color(0xFFC62828),
      'watch' => const Color(0xFFEF6C00),
      'unknown' => Colors.blueGrey,
      _ => const Color(0xFF2E7D32),
    };
    return SectionCard(
      title: '整体入网与基站压力评估',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '窗口 ${_fmtHm(r.windowStartMs)}~${_fmtHm(r.windowEndMs)} ｜ 时间范围 ${r.windowHours} 小时 ｜ 每格 ${r.bucketMinutes} 分钟',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, height: 1.5),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _sharing ? null : _exportCsv,
                icon: const Icon(Icons.download, size: 18),
                label: Text(_sharing ? '导出中…' : '导出CSV'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: verdictColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: verdictColor.withValues(alpha: 0.4)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  r.networkLevel == 'good'
                      ? Icons.check_circle_outline
                      : r.networkLevel == 'unknown'
                          ? Icons.help_outline
                          : Icons.warning_amber_rounded,
                  color: verdictColor,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '整批入网状态：${r.networkVerdict}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: verdictColor,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip('导入', '${r.importedCount}', const Color(0xFF1565C0)),
              _chip('台账匹配', '${r.matchedCount}', const Color(0xFF1565C0)),
              _chip('统计口径', r.onlyOnline ? '仅在线' : '全部', const Color(0xFF2E7D32)),
              if (r.onlyOnline && r.filteredOfflineCount > 0)
                _chip('过滤离线', '${r.filteredOfflineCount} 台', Colors.blueGrey),
              _chip('窗口有002', '${r.dataDeviceCount}', const Color(0xFF00695C)),
              _chip('当前在线', '${r.onlineNow}', const Color(0xFF2E7D32)),
              _chip('整批中位数', r.batchMedian.toStringAsFixed(1), const Color(0xFF00695C)),
              _chip('严重落后', '$severe', const Color(0xFFC62828)),
              _chip('中等落后', '$medium', const Color(0xFFEF6C00)),
              _chip('剧烈波动', '$high', const Color(0xFFC62828)),
              _chip('中等波动', '$mediumVol', const Color(0xFFEF6C00)),
            ],
          ),
          const SizedBox(height: 8),
          if (r.onlyOnline) ...[
            Text(
              '统计口径：仅在线设备'
              '${r.filteredOfflineCount > 0 ? '（已过滤离线/关机 ${r.filteredOfflineCount} 台，不参与任何统计与显示）' : ''}；'
              '每个时间格只算该格内上报了 002 心跳的设备。',
              style: const TextStyle(fontSize: 11.5, color: Colors.black54, height: 1.5),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            '整批同步性：${r.syncLabel}（平均同向比 ${(r.syncAvg * 100).round()}%）',
            style: const TextStyle(fontSize: 12, color: Colors.black87, height: 1.5),
          ),
          if (r.sampled) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF3E0),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFFFCC80)),
              ),
              child: Text(
                '数据量较大：该时间窗全量 ${r.totalPages} 页（${r.totalRows} 条记录），'
                '超过每次查询预算 ${BatchSignalRunner.maxHeartbeatPages} 页，'
                '已等间隔抽样 ${r.fetchedPages} 页（约 ${(r.sampleRate * 100).toStringAsFixed(r.sampleRate >= 0.1 ? 0 : 1)}%）。\n'
                '抽样模式下覆盖率绝对值偏低是抽样造成的；趋势、同步性和「骤降」的相对变化仍可参考。',
                style: const TextStyle(fontSize: 11.5, color: Color(0xFF8D4E00), height: 1.55),
              ),
            ),
          ],
          const SizedBox(height: 8),
          const Text(
            '入网事件（来自整批心跳）：',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          if (r.networkEvents.isEmpty)
            const Text(
              '未发现「集中掉线」或「整批平均信号同步恶化」的时间格。',
              style: TextStyle(fontSize: 11.5, color: Colors.black54, height: 1.55),
            )
          else
            for (final e in r.networkEvents)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '• $e',
                  style: const TextStyle(fontSize: 11.5, color: Color(0xFFB71C1C), height: 1.55),
                ),
              ),
          const SizedBox(height: 10),
          const Divider(height: 1),
          const SizedBox(height: 8),
          const Text(
            '基站压力分析：能看什么 / 看不了什么',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            '✅ 能侧面看的（设备侧症状）：上面的事件全部来自整批设备的 002 心跳——'
            '某一格有信号设备数骤降 = 集中掉线/未上报；整批平均信号同步下跌且多数设备同向变化 = '
            '疑似同一片区信号恶化；两者同时出现通常意味着空口拥塞或网络侧异常。\n'
            '❌ 看不了的（没有数据源）：平台心跳只有设备模组上报的 4g_rssi 档位（0~31），'
            '没有基站小区/扇区 ID、PRB 利用率、空口干扰、上下行吞吐、接入时延等网管/信令数据，'
            '也没有设备精确经纬度，无法定位到具体基站，所以不能直接断定「某台基站瘫痪」。\n'
            '✅ 建议：看到「风险」或连续多格同步下跌时，先降速/分批开机，再联系运营商核查；'
            '本页结论只能作为预警信号，不能当基站侧的验收数据。',
            style: TextStyle(fontSize: 11.5, color: Colors.black87, height: 1.6),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 结果：趋势

  Widget _buildTrendCard(BatchSignalResult r) {
    final bucketCount = r.buckets.length;
    return SectionCard(
      title: '整批平均信号趋势（每格 ${r.bucketMinutes} 分钟）',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '每个点 = 该格内所有有数据设备的平均 4g_rssi（每台设备取格内最新一条 002，按台平均）；'
            '整批中位数 ${r.batchMedian.toStringAsFixed(1)} ｜ $bucketCount 格 ｜ '
            '${r.syncLabel}（平均同向比 ${(r.syncAvg * 100).round()}%）',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, height: 1.5),
          ),
          const SizedBox(height: 8),
          BatchSignalChart(
            buckets: r.buckets,
            bucketMinutes: r.bucketMinutes,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: const [
              _LegendDot(color: Color(0xFF1E88E5), label: '整批平均'),
              _LegendDot(color: Color(0xFF90CAF9), label: '该格最低~最高'),
              _LegendDot(color: Color(0xFFE57373), label: '合格线 23'),
              _LegendDot(color: Color(0xFFB0BEC5), label: '该格无数据'),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            '怎么看同步好/同步坏：若相邻两格大多数设备朝同一方向变化（同向比高），'
            '整批平均线上升=同步变好、下降=同步变差；若各设备方向不一致，平均线会显得平，但同向比会低。',
            style: TextStyle(fontSize: 11, color: Colors.black54, height: 1.55),
          ),
          const SizedBox(height: 10),
          const Text(
            '每个时间格数据',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          BatchBucketTable(
            buckets: r.buckets,
            bucketMinutes: r.bucketMinutes,
          ),
          const SizedBox(height: 4),
          const Text(
            '表格可左右滑动；行多时表内上下滑动。'
            '平均 = 格内设备均值；标准差 = 设备间离散度（越小整批越整齐）；'
            '覆盖 = 有 002 的设备 / 台账匹配设备；同向比 = 与整批平均同向变化的设备占变动设备的比例。',
            style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
          ),
          const SizedBox(height: 12),
          const Text(
            '在线覆盖率（每格有 002 的设备 / 台账匹配设备）',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          BatchCoverageChart(
            buckets: r.buckets,
            bucketMinutes: r.bucketMinutes,
          ),
          const SizedBox(height: 4),
          Text(
            r.sampled
                ? '抽样模式下覆盖率绝对值会偏低（本次约 ${(r.sampleRate * 100).toStringAsFixed(r.sampleRate >= 0.1 ? 0 : 1)}%），重点看相邻格是否骤降。'
                : '某一格覆盖率明显掉下去 = 该时段多数设备没上报/掉线，结合上面的「入网事件」一起看。',
            style: const TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 结果：落后设备

  Widget _buildOutlierCard(BatchSignalResult r) {
    final severe = r.outliers
        .where((d) => d.outlierLevel == OutlierLevel.severe)
        .length;
    final medium = r.outliers.length - severe;
    return SectionCard(
      title: '信号最低值 & 明显落后设备',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip('窗口最低读数', '${r.dataDeviceCount > 0 ? r.minValue : '—'}', const Color(0xFFC62828)),
              _chip('命中设备', '${r.minDevices.length} 台', const Color(0xFFC62828)),
              _chip('严重落后', '$severe 台', const Color(0xFFC62828)),
              _chip('中等落后', '$medium 台', const Color(0xFFEF6C00)),
            ],
          ),
          const SizedBox(height: 8),
          if (r.minDevices.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF5F5),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFFFCDD2)),
              ),
              child: Text(
                '出现过最低读数 ${r.minValue} 的设备（${r.minDevices.length} 台）：'
                '${r.minDevices.take(12).map((d) => d.deviceNo.isEmpty ? d.sn : '${d.sn}（${d.deviceNo}）').join('、')}'
                '${r.minDevices.length > 12 ? ' 等' : ''}',
                style: const TextStyle(fontSize: 11.5, color: Color(0xFFB71C1C), height: 1.55),
              ),
            ),
          const SizedBox(height: 8),
          BatchOutlierTable(
            devices: r.outliers,
            bucketCount: r.buckets.length,
          ),
          const SizedBox(height: 6),
          Text(
            '算法（透明规则，便于人工复核）：\n'
            '• 基准 = 全批有数据设备「中位数」的中位数（抗个别异常值，不用平均数拉偏）；\n'
            '• 严重落后 = 中位数比基准低 ≥6 档，或 中位数 ≤16，或（中位数 <20 且 ≥70% 心跳 <23），'
            '或 窗口内完全没有 002 心跳/台账查不到；\n'
            '• 中等落后 = 中位数比基准低 ≥3 档，或 中位数 <23（整批基准 ≥23），'
            '或 ≥80% 心跳 <23，或 心跳覆盖明显偏低（≤ 整批中位 40% 且少 2 格以上，可能掉线/上报少，不代表信号弱）。\n'
            '阈值是经验值，表格里「原因」列会写清触发了哪几条；表格可左右滑动，行多时表内上下滑动。',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade700, height: 1.55),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 结果：波动设备

  Widget _buildVolatileCard(BatchSignalResult r) {
    final high = r.volatileDevices
        .where((d) => d.volatility == VolatilityLevel.high)
        .length;
    final medium = r.volatileDevices.length - high;
    final stable = r.devices
        .where((d) => d.volatility == VolatilityLevel.stable)
        .length;
    final insufficient = r.devices
        .where((d) => d.volatility == VolatilityLevel.insufficient)
        .length;
    return SectionCard(
      title: '信号剧烈波动设备',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip('剧烈波动', '$high 台', const Color(0xFFC62828)),
              _chip('中等波动', '$medium 台', const Color(0xFFEF6C00)),
              _chip('平稳', '$stable 台', const Color(0xFF2E7D32)),
              _chip('数据不足', '$insufficient 台', Colors.blueGrey),
            ],
          ),
          const SizedBox(height: 8),
          BatchVolatileTable(devices: r.volatileDevices),
          const SizedBox(height: 6),
          Text(
            '算法（按单台设备窗口内相邻 002 心跳算）：\n'
            '• 剧烈波动 = 极差（最高−最低）≥12 档，或 标准差 ≥4.0（≥4 个点），或 大跳变 ≥3 次；\n'
            '• 中等波动 = 极差 ≥7 档，或 标准差 ≥2.8（≥4 个点），或 大跳变 ≥2 次；\n'
            '• 大跳变 = 相邻两条 002 间隔 ≤30 分钟且变化 ≥6 档（抽样模式下跳变间隔会拉大，实际按取到的样本算）。\n'
            '注意：波动大 ≠ 信号差（整批都在动也会显得波动），要和上面的落后表、平均趋势一起看；'
            '表格可左右滑动，行多时表内上下滑动。',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade700, height: 1.55),
          ),
        ],
      ),
    );
  }

  static String _fmtHm(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(t.month)}/${p(t.day)} ${p(t.hour)}:${p(t.minute)}';
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.black87)),
      ],
    );
  }
}

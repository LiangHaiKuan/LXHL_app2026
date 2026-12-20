import 'package:flutter/material.dart';

import '../../widgets/section_card.dart';
import '../common_services.dart';
import '../webdav/dav_paths.dart';
import 'csv_upload_models.dart';
import 'csv_upload_service.dart';

/// 「CSV表格自动上传」独立页面（入口：更多 -> 通用基础模块 -> CSV表格上传）。
///
/// 展示自动上传开关（默认开）与功能说明/当前登记目录/上传记录汇总；
/// 实际上传由 [CsvUploadService] 在 CSV 导出写完时立刻触发（不再按 10 分钟定时）。
class CsvUploadPage extends StatefulWidget {
  const CsvUploadPage({super.key, required this.services});

  final CommonServices services;

  @override
  State<CsvUploadPage> createState() => _CsvUploadPageState();
}

class _CsvUploadPageState extends State<CsvUploadPage> {
  CsvUploadService get _svc => widget.services.csvUpload;

  bool _loading = true;
  bool _busy = false;
  bool _syncing = false;
  bool _enabled = true;
  String? _error;
  String? _syncMessage;
  bool _syncError = false;
  List<String> _dirs = const [];
  List<CsvUploadRecord> _records = const [];
  String _ledgerPath = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _svc.start();
      final dirs = await _svc.registeredDirectories();
      final records = await _svc.loadLedger();
      final path = await _svc.ledgerFilePath();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _enabled = _svc.enabled;
        _dirs = dirs;
        _records = records;
        _ledgerPath = path;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _setEnabled(bool value) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _svc.setEnabled(value);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _enabled = _svc.enabled;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '切换自动上传失败：$e';
      });
    }
  }

  /// 立刻扫描已登记目录并上传。
  Future<void> _syncNow() async {
    if (_syncing || _loading) return;
    setState(() {
      _syncing = true;
      _syncMessage = null;
      _syncError = false;
      _error = null;
    });
    try {
      final result = await _svc.scanAndUpload();
      final records = await _svc.loadLedger();
      final dirs = await _svc.registeredDirectories();
      final path = await _svc.ledgerFilePath();
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _enabled = _svc.enabled;
        _records = records;
        _dirs = dirs;
        _ledgerPath = path;
        _syncError = result.failed > 0;
        final errs = result.errors.isEmpty
            ? ''
            : '；失败明细：${result.errors.take(3).join('；')}'
                '${result.errors.length > 3 ? ' 等 ${result.errors.length} 条' : ''}';
        _syncMessage = '同步完成：扫描 ${result.scanned} 个，上传 ${result.uploaded} 个，'
            '跳过 ${result.skipped} 个，失败 ${result.failed} 个$errs';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _syncError = true;
        _syncMessage = '同步失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final appCode = widget.services.config.appCode;
    final uploaded =
        _records.where((r) => r.status == CsvUploadStatus.uploaded).length;
    final failed =
        _records.where((r) => r.status == CsvUploadStatus.failed).length;
    final pending =
        _records.where((r) => r.status == CsvUploadStatus.pending).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('CSV表格自动上传'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            tooltip: '刷新状态',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SectionCard(
            title: 'CSV 上传（导出即传）',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _enabled,
                  onChanged: (_loading || _busy) ? null : _setEnabled,
                  title: const Text('CSV 导出写完立刻上传云端'),
                  subtitle: Text(
                    _enabled
                        ? '已开启（默认开启）：云端导出文件写完立刻上传；启动补传、失败 30 秒后重试'
                        : '已关闭：不会自动上传（登记目录/手动调用仍可上传）',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                if (_loading) ...[
                  const SizedBox(height: 4),
                  const LinearProgressIndicator(),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  _messageBox(_error!, isError: true),
                ],
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: (_syncing || _loading) ? null : _syncNow,
                  icon: const Icon(Icons.sync),
                  label: Text(_syncing ? '正在同步…' : '立刻同步'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 42),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '点一下立刻扫描已登记目录并上传（平时导出写完会自动触发，不需要手动点）。',
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                ),
                if (_syncing) ...[
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(),
                ],
                if (_syncMessage != null) ...[
                  const SizedBox(height: 8),
                  _messageBox(_syncMessage!, isError: _syncError),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '功能说明',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                _Bullet('App 层把会产生 CSV 的文件夹登记给本库：'
                    'CommonServices.instance.csvUpload.registerDirectory("目录路径")，'
                    '可登记多个；调用后自动启用（默认开）。'),
                _Bullet('云端导出文件写完即触发上传（无需等定时扫描）；App 启动补传未传文件，'
                    '上传失败隔 30 秒自动重试。'),
                _Bullet('上传路径：{App目录}/CSV/{YYYY-MM}/文件名（按 CSV 修改时间归月）；'
                    '同月目录重名自动在扩展名前加 _01/_02，不覆盖已有文件。'),
                _Bullet('本地维护「CSV 上传记录表」（CSV 文件）：记录每个文件的 '
                    'local_path / size_bytes / modified_ms / status / remote_path / error / updated_at。'),
                _Bullet('已上传且本地未变化的文件不会重复上传；未上传或失败的文件下一轮自动重试，'
                    '保证不重复传、不遗漏。'),
                _Bullet('上传成功后不会删除本地 CSV 文件；本库只负责上传，不解析 CSV 内容。'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '当前状态',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _row('云端目录', DavPaths.csvMonthDir(appCode, 'YYYY-MM')),
                _row('记录表', _ledgerPath.isEmpty ? '读取中…' : _ledgerPath),
                _row(
                  '记录统计',
                  '已上传 $uploaded · 失败 $failed · 待上传 $pending',
                ),
                const SizedBox(height: 4),
                const Text(
                  '已登记目录',
                  style: TextStyle(fontSize: 12.5, color: Colors.blueGrey),
                ),
                if (_dirs.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Text(
                      '（暂无；等待 App 层调用 registerDirectory 登记）',
                      style: TextStyle(fontSize: 12.5, color: Colors.blueGrey),
                    ),
                  )
                else
                  for (final d in _dirs)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        d,
                        style: const TextStyle(fontSize: 12.5, height: 1.4),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12.5, color: Colors.blueGrey),
            ),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontSize: 12.5, height: 1.45)),
          ),
        ],
      ),
    );
  }

  Widget _messageBox(String text, {required bool isError}) {
    final bg = isError ? const Color(0xFFFFEBEE) : const Color(0xFFE8F5E9);
    final fg = isError ? const Color(0xFFC62828) : const Color(0xFF2E7D32);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: fg, height: 1.45),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 6, right: 6),
            child: Icon(Icons.circle, size: 5, color: Colors.blueGrey),
          ),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 12.5, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

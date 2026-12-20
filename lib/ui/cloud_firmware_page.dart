import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../common/webdav/dav_models.dart';
import '../series/product_series.dart';
import '../util/cloud_firmware.dart';
import 'firmware_picker.dart';

/// 云端固件列表页（坚果云 `Batch-OTA/bin/<系列>/`，只读）。
///
/// - 默认模式：列叶子目录下的「当前固件」；
/// - [archived] = true：列叶子目录 `holiday/` 里的「历史固件」；
/// - 点「使用此固件」→ 下载到本机缓存（保存名去掉 `##注释`）→ 返回
///   [PickedFirmware] 给首页，直接作为本次批量 OTA 的固件。
class CloudFirmwarePage extends StatefulWidget {
  const CloudFirmwarePage({
    super.key,
    required this.series,
    this.model,
    this.archived = false,
  });

  final ProductSeries series;

  /// 自营SN码系列的型号（其它系列为 null）。
  final CloudFirmwareModel? model;

  /// true = 查看 `holiday/` 历史固件。
  final bool archived;

  @override
  State<CloudFirmwarePage> createState() => _CloudFirmwarePageState();
}

class _CloudFirmwarePageState extends State<CloudFirmwarePage> {
  final TextEditingController _searchCtl = TextEditingController();

  bool _loading = true;
  String? _error;
  List<CloudFirmwareFile> _files = const [];

  String? _downloadingName;
  int _received = 0;
  int? _total;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  String get _currentDir {
    final leaf = CloudFirmwareLibrary.leafDir(widget.series, model: widget.model);
    return widget.archived ? '$leaf/holiday' : leaf;
  }

  String get _title {
    final base = widget.archived ? '历史固件' : '云端固件';
    final model = widget.model;
    final suffix = model == null
        ? widget.series.displayName
        : '${widget.series.displayName} · ${model.label}';
    return '$base · $suffix';
  }

  String _describeError(Object e) {
    if (e is DavException) {
      if (e.statusCode == 401) {
        return '坚果云认证失败（401）：${e.message}';
      }
      if (e.statusCode == kDavTrafficQuotaExceededCode) {
        return '本机云盘流量已达上限：${e.message}';
      }
      return '云端固件请求失败（${e.statusCode}）：${e.message}';
    }
    return '读取云端固件失败：$e';
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final files = await CloudFirmwareLibrary.list(
        widget.series,
        model: widget.model,
        archived: widget.archived,
      );
      if (!mounted) return;
      setState(() {
        _files = files;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _describeError(e);
        _loading = false;
      });
    }
  }

  List<CloudFirmwareFile> get _visibleFiles {
    final kw = _searchCtl.text.trim().toLowerCase();
    if (kw.isEmpty) return _files;
    return _files
        .where((f) =>
            f.originalName.toLowerCase().contains(kw) ||
            f.note.toLowerCase().contains(kw))
        .toList(growable: false);
  }

  /// 进 `holiday/` 历史固件页；在历史页选中并下载的固件要一路带回首页。
  Future<void> _openHistory() async {
    final picked = await Navigator.of(context).push<PickedFirmware>(
      MaterialPageRoute(
        builder: (_) => CloudFirmwarePage(
          series: widget.series,
          model: widget.model,
          archived: true,
        ),
      ),
    );
    if (picked != null && mounted) {
      Navigator.of(context).pop(picked);
    }
  }

  Future<void> _useFirmware(CloudFirmwareFile fw) async {
    if (_downloadingName != null) return;
    setState(() {
      _downloadingName = fw.fileName;
      _received = 0;
      _total = fw.size;
    });
    try {
      final file = await CloudFirmwareLibrary.downloadToCache(
        fw,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total ?? fw.size;
          });
        },
      );
      // 与本地选文件一致：做一份连续拷贝，保证协议层 buffer 起点正确。
      final bytes = Uint8List.fromList(await file.readAsBytes());
      if (!mounted) return;
      final picked = PickedFirmware(
        data: ByteData.sublistView(bytes),
        name: fw.originalName,
        size: bytes.length,
      );
      Navigator.of(context).pop(picked);
    } catch (e) {
      if (!mounted) return;
      setState(() => _downloadingName = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('下载失败：${_describeError(e)}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: Column(
        children: [
          _buildHeader(context),
          Expanded(child: _buildBody(context)),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.cloud_outlined, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '坚果云：$_currentDir',
                    style: theme.textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (!widget.archived) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _downloadingName == null ? _openHistory : null,
                icon: const Icon(Icons.history, size: 18),
                label: const Text('历史固件（holiday）'),
              ),
            ),
          ],
          if (!_loading && _error == null && _files.isNotEmpty) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _searchCtl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 20),
                hintText: '搜索固件名 / 用途注释 / 版本号',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_outlined, size: 44, color: cs.error),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_files.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.inventory_2_outlined, size: 44, color: cs.outline),
              const SizedBox(height: 12),
              Text(
                widget.archived ? '无历史固件（holiday 为空或不存在）' : '该系列暂无固件',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 6),
              Text(
                _currentDir,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
              ),
            ],
          ),
        ),
      );
    }
    final visible = _visibleFiles;
    if (visible.isEmpty) {
      return Center(
        child: Text('没有匹配「${_searchCtl.text.trim()}」的固件'),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: visible.length,
      separatorBuilder: (context, index) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final fw = visible[index];
        final downloading = _downloadingName == fw.fileName;
        return _CloudFirmwareCard(
          file: fw,
          downloading: downloading,
          anyDownloading: _downloadingName != null,
          received: _received,
          total: _total,
          onUse: () => _useFirmware(fw),
        );
      },
    );
  }
}

class _CloudFirmwareCard extends StatelessWidget {
  const _CloudFirmwareCard({
    required this.file,
    required this.downloading,
    required this.anyDownloading,
    required this.received,
    required this.total,
    required this.onUse,
  });

  final CloudFirmwareFile file;
  final bool downloading;
  final bool anyDownloading;
  final int received;
  final int? total;
  final VoidCallback onUse;

  String _formatModified(String raw) {
    try {
      final dt = HttpDate.parse(raw).toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
          '${two(dt.hour)}:${two(dt.minute)}';
    } catch (_) {
      return raw;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final size = file.size;
    final hasTotal = total != null && total! > 0;
    final progressValue =
        downloading && hasTotal ? (received / total!).clamp(0.0, 1.0) : null;
    final percent =
        downloading && hasTotal ? (received / total! * 100).toStringAsFixed(0) : null;
    final meta = <String>[
      if (size != null) formatFileSize(size!),
      if (file.lastModified != null) _formatModified(file.lastModified!),
    ].join(' · ');

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cs.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  file.archived ? Icons.history : Icons.memory,
                  size: 20,
                  color: cs.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    file.originalName,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                if (file.archived)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: cs.tertiaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '归档',
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: cs.onTertiaryContainer),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '说明：${file.displayNote}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: file.note.isEmpty ? cs.outline : cs.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                meta,
                style:
                    theme.textTheme.labelSmall?.copyWith(color: cs.outline),
              ),
            ],
            const SizedBox(height: 10),
            if (downloading) ...[
              LinearProgressIndicator(value: progressValue),
              const SizedBox(height: 4),
              Text(
                hasTotal
                    ? '下载中… ${formatFileSize(received)} / '
                        '${formatFileSize(total!)}（$percent%）'
                    : '下载中… ${formatFileSize(received)}',
                style: theme.textTheme.labelSmall,
              ),
            ] else
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: anyDownloading ? null : onUse,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('使用此固件'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

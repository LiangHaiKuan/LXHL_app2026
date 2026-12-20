import 'package:flutter/material.dart';

import '../../widgets/section_card.dart';
import '../common_services.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';
import 'cloud_txt_service.dart';

/// 「云TXT文本」独立页面（入口：更多 -> 通用基础模块 -> 云TXT文本）。
///
/// 多 App 共用的纯文本文件（架构文档 §6.8），用法与「问题反馈」一致，只是
/// 路径换成总目录下的共享文件 `LXHL_app_data/云TXT文本.TXT`：
/// - 进入页面自动 GET 一次，显示在编辑框；
/// - 用户继续手写修改，点「推送（覆盖云端）」全量 PUT 覆盖；
/// - 只保留手动「刷新」按钮，不做自动刷新 / 定时轮询；
/// - 推送失败保留本地内容并提示，可稍后重试。
class CloudTxtPage extends StatefulWidget {
  const CloudTxtPage({super.key, required this.services});

  final CommonServices services;

  @override
  State<CloudTxtPage> createState() => _CloudTxtPageState();
}

class _CloudTxtPageState extends State<CloudTxtPage> {
  CloudTxtService get _cloudTxt => widget.services.cloudTxt;

  final TextEditingController _ctrl = TextEditingController();

  /// 上次成功拉取/推送的云端文本，用来判断本地是否有未同步修改。
  String _lastSynced = '';
  bool _loading = true;
  bool _pushing = false;
  bool _dirty = false;
  String? _error;
  String _status = '正在拉取云端文本…';
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onTextChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fetch(confirmDiscard: false);
    });
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onTextChanged);
    _ctrl.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (!mounted) return;
    final dirty = _ctrl.text != _lastSynced;
    setState(() => _dirty = dirty);
  }

  String _clock() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
  }

  String _describeError(Object e) {
    if (e is CommonModuleException) return e.message;
    if (e is DavException) {
      final code = e.statusCode;
      if (code == 401) return '坚果云鉴权失败（401）：应用密码错误或已被删除';
      if (code == 403) return '坚果云拒绝访问（403）：请确认网页端已关闭微信二次验证';
      if (code == 404) return '云端文件不存在（404）';
      if (code == 429 || code == 503) return '坚果云请求过多/繁忙（$code），请稍后再试';
      return 'WebDAV 失败（$code）：${e.message}';
    }
    return '$e';
  }

  Future<bool?> _confirm(String title, String message, String action) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
  }

  Future<void> _fetch({bool confirmDiscard = true}) async {
    if (_pushing) return;
    if (confirmDiscard && _dirty) {
      final ok = await _confirm(
        '放弃本地修改？',
        '重新拉取云端「云TXT文本.TXT」会覆盖编辑框里尚未推送的内容。',
        '继续拉取',
      );
      if (ok != true || !mounted) return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _status = '正在拉取云端文本…';
      _statusIsError = false;
    });
    try {
      final text = await _cloudTxt.fetchText();
      if (!mounted) return;
      _lastSynced = text;
      _ctrl.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      setState(() {
        _loading = false;
        _dirty = false;
        _error = null;
        _status = '已从云端拉取（${_clock()}）';
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '拉取云端文本失败：${_describeError(e)}';
        _status = '拉取失败，编辑框保留当前内容';
        _statusIsError = true;
      });
    }
  }

  Future<void> _push() async {
    if (_loading || _pushing) return;
    final text = _ctrl.text;
    if (text.trim().isEmpty) {
      final ok = await _confirm(
        '推送空内容？',
        '编辑框是空的；推送会清空云端的「云TXT文本.TXT」（所有 App 共用）。',
        '清空并推送',
      );
      if (ok != true || !mounted) return;
    }
    setState(() {
      _pushing = true;
      _error = null;
      _status = '正在同步到云端…';
      _statusIsError = false;
    });
    try {
      await _cloudTxt.pushText(text);
      if (!mounted) return;
      _lastSynced = text;
      setState(() {
        _pushing = false;
        _dirty = false;
        _status = '已同步到云端（${_clock()}）';
        _statusIsError = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已同步到云端 云TXT文本.TXT')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pushing = false;
        _error = '同步到云端失败：${_describeError(e)}（本地内容已保留，可稍后重试）';
        _status = '同步失败';
        _statusIsError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _loading || _pushing;
    final editState = _dirty
        ? '有本地修改，尚未同步'
        : (_loading ? '拉取中…' : '与云端一致');
    return Scaffold(
      appBar: AppBar(
        title: const Text('云TXT文本'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            tooltip: '刷新（重新拉取云端）',
            onPressed: busy ? null : () => _fetch(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionCard(
              title: '云端共享文本（所有 App 共用一份）',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _infoRow('云端路径', 'LXHL_app_data/${DavPaths.cloudTxtFile}'),
                  _infoRow('编辑状态', editState),
                  _infoRow('字数', '${_ctrl.text.length} 字'),
                  _infoRow('同步状态', _status, error: _statusIsError),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : () => _fetch(),
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: Text(_loading ? '拉取中…' : '刷新（拉取云端）'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : _push,
                    icon: _pushing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.cloud_upload_outlined),
                    label: Text(_pushing ? '同步中…' : '推送（覆盖云端）'),
                  ),
                ),
              ],
            ),
            if (_loading) ...[
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFEBEE),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFEF9A9A)),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFFB71C1C),
                    height: 1.45,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFCFD8DC)),
                ),
                child: TextField(
                  controller: _ctrl,
                  enabled: !busy,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  keyboardType: TextInputType.multiline,
                  style: const TextStyle(fontSize: 14, height: 1.5),
                  decoration: const InputDecoration(
                    hintText:
                        '在这里填写要在各 App 之间共用的 TXT 文本…\n写完后点「推送（覆盖云端）」同步到 云TXT文本.TXT',
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.all(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value, {bool error = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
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
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: error ? const Color(0xFFC62828) : Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

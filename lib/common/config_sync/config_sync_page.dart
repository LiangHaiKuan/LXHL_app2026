import 'package:flutter/material.dart';

import '../../widgets/section_card.dart';
import '../common_services.dart';
import '../passcode_vault.dart';
import '../webdav/dav_models.dart';
import 'config_sync_service.dart';

/// 「通用配置上传/下载」独立页面（入口：更多 -> 通用基础模块 -> 通用配置上传下载）。
///
/// 只处理 `{app}/config/default.json` 的原文上传/下载与本地保存，不解析 JSON。
class ConfigSyncPage extends StatefulWidget {
  const ConfigSyncPage({super.key, required this.services});

  final CommonServices services;

  @override
  State<ConfigSyncPage> createState() => _ConfigSyncPageState();
}

class _ConfigSyncPageState extends State<ConfigSyncPage> {
  ConfigSyncService get _svc => widget.services.configSync;

  final TextEditingController _ctrl = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  String _cloudPath = '';
  String _localPath = '';
  String _status = '';
  bool _statusError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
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
      if (code == 404) return '云端配置不存在（404）：$_cloudPath';
      if (code == 429 || code == 503) {
        return '坚果云请求过多/繁忙（$code），请稍后再试';
      }
      return 'WebDAV 失败（$code）：${e.message}';
    }
    return '$e';
  }

  Future<void> _load() async {
    try {
      final cloud = _svc.cloudConfigPath;
      final localPath = await _svc.localConfigPath();
      final localText = await _svc.loadLocalConfigText();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _cloudPath = cloud;
        _localPath = localPath;
        if (localText != null) _ctrl.text = localText;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _status = '读取本地配置失败：${_describeError(e)}';
        _statusError = true;
      });
    }
  }

  Future<void> _download() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '正在从云端下载通用配置…';
      _statusError = false;
    });
    try {
      final text = await _svc.fetchCloudConfigText();
      await _svc.saveLocalConfigText(text);
      if (!mounted) return;
      _ctrl.text = text;
      setState(() {
        _busy = false;
        _status = '已从云端下载并保存到本地配置文件（${_clock()}）；'
            'App 参数解析/生效由 App 层读取本文件处理。';
        _statusError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '下载云端配置失败：${_describeError(e)}';
        _statusError = true;
      });
    }
  }

  Future<void> _upload() async {
    if (_busy) return;
    final text = _ctrl.text;
    if (text.trim().isEmpty) {
      setState(() {
        _status = '本地配置内容为空，无法上传';
        _statusError = true;
      });
      return;
    }
    // 30 天内输过一次正确密码则直接复用，不再弹密码框。
    final expected = widget.services.config.configSyncPassword.trim();
    final saved = await PasscodeVault.recall('config_sync', expected: expected);
    final String pwd;
    if (saved != null) {
      pwd = saved;
    } else {
      final entered = await _askPassword();
      if (entered == null || !mounted) return;
      pwd = entered;
    }
    if (!mounted) return;
    setState(() {
      _busy = true;
      _status = '正在上传本地配置到云端…';
      _statusError = false;
    });
    try {
      await _svc.pushLocalConfigText(text, password: pwd);
      await PasscodeVault.remember('config_sync', pwd);
      await _svc.saveLocalConfigText(text);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '已上传本地配置到云端（${_clock()}）';
        _statusError = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已上传到云端 config/default.json')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '上传配置失败：${_describeError(e)}';
        _statusError = true;
      });
    }
  }

  Future<String?> _askPassword() {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('输入配置上传密码'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
          decoration: const InputDecoration(
            labelText: '上传密码',
            hintText: '把本地配置推送到云端需要密码',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('上传'),
          ),
        ],
      ),
    ).whenComplete(ctrl.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final busy = _loading || _busy;
    return Scaffold(
      appBar: AppBar(
        title: const Text('通用配置上传/下载'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SectionCard(
            title: '云端通用配置',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _row('云端路径', _cloudPath.isEmpty ? '读取中…' : _cloudPath),
                _row('本地文件', _localPath.isEmpty ? '读取中…' : _localPath),
                const SizedBox(height: 6),
                const Text(
                  '本库只负责 JSON 文档原文的上传/下载，不解析 JSON；'
                  '下载后可把云端配置保存到本地供 App 读取，'
                  '上传时把文本框里的本地配置原文覆盖到云端（需输入密码，默认 lhk）。',
                  style: TextStyle(fontSize: 12.5, color: Colors.blueGrey, height: 1.5),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '本地配置原文（只做传输，不解析）',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _ctrl,
                  enabled: !busy,
                  minLines: 8,
                  maxLines: 16,
                  keyboardType: TextInputType.multiline,
                  style: const TextStyle(fontSize: 12.5, height: 1.45),
                  decoration: const InputDecoration(
                    hintText: '本地 default.json 原文；点「从云端下载配置」会覆盖为云端内容',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : _download,
                        icon: const Icon(Icons.cloud_download_outlined, size: 18),
                        label: Text(_busy ? '处理中…' : '从云端下载配置'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy ? null : _upload,
                        icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                        label: const Text('上传本地配置到云端'),
                      ),
                    ),
                  ],
                ),
                if (_loading) ...[
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(),
                ],
                if (_status.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _messageBox(_status, isError: _statusError),
                ],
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

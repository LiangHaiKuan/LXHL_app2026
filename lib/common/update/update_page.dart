import 'package:flutter/material.dart';

import '../../widgets/section_card.dart';
import '../common_services.dart';
import '../common_config.dart';
import '../passcode_vault.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';
import 'update_models.dart';
import 'update_service.dart';

/// 下载并解压出 APK 后，用户选择的下一步动作。
enum _AfterDownloadAction { install, export, cancel }

/// 「软件更新」独立页面（入口：更多 -> 通用基础模块 -> 软件更新）。
///
/// - 自己更新：检查 `{app}/update/` 最大版本 → 下载（带进度）→ 解压取 apk →
///   弹窗三选一：安装 APK / 导出 APK / 取消；
///   App 启动时每天自动检查 1 次（见 `main.dart`），本页按钮可随时手动检查。
/// - 内测版本：默认只更新本 App；输入内测密码（`lxhl`）解锁后才发现/下载其他系列 App。
class UpdatePage extends StatefulWidget {
  const UpdatePage({super.key, required this.services});

  final CommonServices services;

  @override
  State<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  UpdateService get _update => widget.services.update;
  CommonConfig get _cfg => widget.services.config;

  UpdateCheckResult? _selfCheck;
  bool _checking = false;
  String? _checkError;
  bool _loadingChangelog = false;

  final TextEditingController _betaCtrl = TextEditingController();
  bool _unlocking = false;
  String? _betaMessage;
  bool _betaError = false;

  List<RemoteApp>? _otherApps;
  bool _discovering = false;
  String? _discoverError;

  // 下载/解压/安装进度：同一时刻只跑一个任务。
  // key：`self` 或 `remote:{appCode}`。
  String? _busyKey;
  String _busyStage = '';
  int _received = 0;
  int? _total;
  double? _progress;
  DateTime? _lastProgressAt;

  // 最近一次任务结果（成功提示 / 失败原因）。
  String? _resultKey;
  String? _resultMessage;
  bool _resultIsError = false;

  @override
  void initState() {
    super.initState();
    _restoreRememberedBeta();
  }

  /// 30 天内输过一次内测密码则自动解锁，不再要求重复输入。
  Future<void> _restoreRememberedBeta() async {
    final pwd =
        await PasscodeVault.recall('beta', expected: _cfg.betaPassword);
    if (pwd == null) return;
    final res = await _update.unlockBeta(pwd);
    if (!mounted || !res.granted) return;
    setState(() {
      _betaMessage = res.message;
      _betaError = false;
    });
    await _discoverOtherApps();
  }

  @override
  void dispose() {
    _betaCtrl.dispose();
    super.dispose();
  }

  String _describeError(Object e) {
    if (e is CommonModuleException) return e.message;
    if (e is DavException) {
      final code = e.statusCode;
      if (code == 401) {
        return '坚果云鉴权失败（401）：应用密码错误或已被删除；${e.message}';
      }
      if (code == 403) {
        return '坚果云拒绝访问（403）：请确认网页端已关闭微信二次验证；${e.message}';
      }
      if (code == 404) {
        return '云端路径不存在（404）：${e.message}';
      }
      if (code == 429 || code == 503) {
        return '坚果云请求过多/繁忙（$code）：请等几分钟再试；${e.message}';
      }
      return 'WebDAV 失败（$code）：${e.message}';
    }
    return '$e';
  }

  static String _formatBytes(int? bytes) {
    if (bytes == null || bytes < 0) return '未知大小';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
  }

  Future<void> _checkNow() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _checkError = null;
    });
    try {
      final result = await _update.checkSelfUpdate();
      if (!mounted) return;
      setState(() => _selfCheck = result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkError = _describeError(e));
    } finally {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  /// 拉取云端 `更新记录.txt` 并原样整段展示（不解析、不修饰）。
  ///
  /// 404 / 0 字节 / GET 失败 → 显示「暂无更新说明」，不弹错误、不阻断更新。
  Future<void> _showChangelog() async {
    if (_loadingChangelog) return;
    setState(() => _loadingChangelog = true);
    String text = '';
    try {
      text = await _update.fetchChangelog();
    } catch (_) {
      text = '';
    } finally {
      if (mounted) setState(() => _loadingChangelog = false);
    }
    if (!mounted) return;
    final raw = text.trim().isEmpty ? '暂无更新说明' : text;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('更新记录'),
        content: SizedBox(
          width: double.maxFinite,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: SingleChildScrollView(
              child: SelectableText(
                raw,
                style: const TextStyle(fontSize: 13, height: 1.5),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  void _onProgress(String key, int received, int? total) {
    if (!mounted || _busyKey != key) return;
    final now = DateTime.now();
    final last = _lastProgressAt;
    // 进度刷新限流（约 10 次/秒），但完成那一帧必须刷新。
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 100)) {
      final t = total ?? _total;
      if (t == null || received < t) return;
    }
    _lastProgressAt = now;
    setState(() {
      _received = received;
      _total = total ?? _total;
      final t = total ?? _total;
      _progress =
          (t != null && t > 0) ? (received / t).clamp(0.0, 1.0).toDouble() : null;
    });
  }

  /// 下载（带进度）→ 解压出 apk → 三选一：安装 APK / 导出 APK / 取消。
  Future<void> _runDownloadFlow(String key, AppRelease release) async {
    if (_busyKey != null) return;
    setState(() {
      _busyKey = key;
      _busyStage = '正在下载 ${release.fileName}';
      _received = 0;
      _total = release.sizeBytes;
      _progress = 0;
      _lastProgressAt = null;
      _resultKey = null;
      _resultMessage = null;
      _resultIsError = false;
    });
    try {
      final zipPath = await _update.downloadReleaseZip(
        release,
        onProgress: (received, total) => _onProgress(key, received, total),
      );
      if (!mounted) return;
      setState(() {
        _busyStage = '下载完成，正在解压出 APK';
        _progress = null;
      });
      final apkPath = await _update.extractApk(zipPath);
      if (!mounted) return;
      setState(() => _busyStage = 'APK 已就绪，请选择：安装 / 导出 / 取消');
      final action = await _askAfterDownload(release);
      if (!mounted) return;
      if (action == _AfterDownloadAction.install) {
        setState(() => _busyStage = '正在调起系统安装器');
        await _update.installApk(apkPath);
        if (!mounted) return;
        _finish(key, '已调起系统安装器：请在系统弹窗点「安装」完成更新');
      } else if (action == _AfterDownloadAction.export) {
        setState(() => _busyStage = '正在导出 APK 到手机「下载」目录');
        final saved = await _update.exportApk(
          apkPath,
          fileName: _apkFileName(release),
        );
        if (!mounted) return;
        _finish(key, 'APK 已导出到：$saved\n可在文件管理的「下载」目录找到');
      } else {
        _finish(key, '已取消（APK 未安装、未导出）');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busyKey = null;
        _resultKey = key;
        _resultMessage = _describeError(e);
        _resultIsError = true;
      });
    }
  }

  /// 解压出 APK 后的三选一弹窗；点外部 / 返回键按「取消」处理。
  Future<_AfterDownloadAction> _askAfterDownload(AppRelease release) async {
    final name = _apkFileName(release);
    final choice = await showDialog<_AfterDownloadAction>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('升级包已就绪'),
        content: Text(
          '已解压出安装包：$name\n\n请选择下一步：\n'
          '· 安装 APK：调起系统安装器\n'
          '· 导出 APK：保存到手机「下载」目录\n'
          '· 取消：不安装也不导出',
          style: const TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(ctx).pop(_AfterDownloadAction.cancel),
            child: const Text('取消'),
          ),
          OutlinedButton(
            onPressed: () =>
                Navigator.of(ctx).pop(_AfterDownloadAction.export),
            child: const Text('导出 APK'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(ctx).pop(_AfterDownloadAction.install),
            child: const Text('安装 APK'),
          ),
        ],
      ),
    );
    return choice ?? _AfterDownloadAction.cancel;
  }

  /// 导出 APK 时使用的文件名：优先把升级包名 `.zip` 换成 `.apk`。
  String _apkFileName(AppRelease release) {
    final base = release.fileName;
    final lower = base.toLowerCase();
    if (lower.endsWith('.zip')) {
      return '${base.substring(0, base.length - 4)}.apk';
    }
    if (lower.endsWith('.apk')) return base;
    return '$base.apk';
  }

  void _finish(String key, String message) {
    if (!mounted) return;
    setState(() {
      _busyKey = null;
      _resultKey = key;
      _resultMessage = message;
      _resultIsError = false;
    });
  }

  Future<void> _unlockBeta() async {
    if (_unlocking) return;
    final pwd = _betaCtrl.text.trim();
    if (pwd.isEmpty) {
      setState(() {
        _betaMessage = '请输入内测密码';
        _betaError = true;
      });
      return;
    }
    setState(() {
      _unlocking = true;
      _betaMessage = null;
      _betaError = false;
    });
    final res = await _update.unlockBeta(pwd);
    if (!mounted) return;
    setState(() {
      _unlocking = false;
      _betaMessage = res.message;
      _betaError = !res.granted;
    });
    if (res.granted) {
      // 内测密码通过：记住 30 天，期间进入本页不再要求输入。
      await PasscodeVault.remember('beta', pwd);
      _betaCtrl.clear();
      FocusScope.of(context).unfocus();
      await _discoverOtherApps();
    }
  }

  Future<void> _discoverOtherApps() async {
    if (_discovering) return;
    setState(() {
      _discovering = true;
      _discoverError = null;
    });
    try {
      final apps = await _update.discoverOtherApps();
      if (!mounted) return;
      setState(() => _otherApps = apps);
    } catch (e) {
      if (!mounted) return;
      setState(() => _discoverError = _describeError(e));
    } finally {
      if (mounted) {
        setState(() => _discovering = false);
      }
    }
  }

  void _lockBeta() {
    _update.lockBeta();
    PasscodeVault.forget('beta');
    setState(() {
      _otherApps = null;
      _discoverError = null;
      _betaMessage = '已锁定内测模式，仅允许更新本 App';
      _betaError = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('软件更新'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _buildInfoCard(_cfg),
          _buildSelfUpdateCard(),
          _buildBetaCard(),
        ],
      ),
    );
  }

  Widget _buildInfoCard(CommonConfig cfg) {
    return SectionCard(
      title: '当前版本',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _line('应用', '${cfg.appName}  v${cfg.appVersion}'),
          _line('App 目录', cfg.appCode),
          _line('升级包目录', DavPaths.updateDir(cfg.appCode)),
          _line('云盘账号', cfg.username),
          _line('凭证状态', cfg.hasDavCredentials ? '已内嵌（可直连坚果云）' : '未配置'),
        ],
      ),
    );
  }

  Widget _buildSelfUpdateCard() {
    final check = _selfCheck;
    final latest = check?.latest;
    final hasUpdate = check?.hasUpdate ?? false;
    return SectionCard(
      title: '本 App 更新',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'App 启动时每天自动检查一次；也可以点下面按钮手动检查。'
            '发现新版本后下载并解压出 APK，随后可选：安装 APK / 导出 APK / 取消，'
            '进度会显示在这里。',
            style: TextStyle(fontSize: 12, color: Colors.black54, height: 1.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: (_checking || _busyKey != null) ? null : _checkNow,
                icon: _checking
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label: Text(_checking ? '正在检查…' : '检查更新'),
              ),
              OutlinedButton.icon(
                onPressed: _loadingChangelog ? null : _showChangelog,
                icon: _loadingChangelog
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.article_outlined),
                label: Text(_loadingChangelog ? '拉取中…' : '查看更新记录'),
              ),
            ],
          ),
          if (_checkError != null) ...[
            const SizedBox(height: 8),
            _messageBox(_checkError!, isError: true),
          ],
          if (check != null) ...[
            const SizedBox(height: 8),
            _messageBox(
              check.message,
              isError: false,
              color: hasUpdate ? const Color(0xFF2E7D32) : Colors.blueGrey,
            ),
            if (latest != null) ...[
              const SizedBox(height: 6),
              _line('云端最新', 'v${latest.version}'),
              _line('升级包', '${latest.fileName}（${_formatBytes(latest.sizeBytes)}）'),
              _line('云端路径', latest.path),
            ],
            if (hasUpdate && latest != null) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _loadingChangelog ? null : _showChangelog,
                icon: const Icon(Icons.article_outlined),
                label: Text(_loadingChangelog ? '拉取中…' : '查看更新内容'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _busyKey != null
                    ? null
                    : () => _runDownloadFlow('self', latest),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  backgroundColor: const Color(0xFF2E7D32),
                ),
                icon: const Icon(Icons.download_for_offline_outlined),
                label: Text('下载升级包 v${latest.version}'),
              ),
            ],
          ],
          _buildActionStatus('self'),
        ],
      ),
    );
  }

  Widget _buildBetaCard() {
    final unlocked = _update.betaUnlocked;
    return SectionCard(
      title: '内测版本 / 其他系列 App',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            unlocked
                ? '内测已解锁：可发现并下载云盘里的其他系列 App'
                    '（只列出 update/ 下真实存在 {目录}-v*.zip 的目录）。'
                : '默认只允许更新本 App。输入内测密码解锁后，'
                    '才会发现并下载其他系列 App。',
            style: const TextStyle(
              fontSize: 12,
              color: Colors.black54,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 8),
          if (!unlocked) ..._betaLockedWidgets() else ..._betaUnlockedWidgets(),
          if (_betaMessage != null) ...[
            const SizedBox(height: 8),
            _messageBox(_betaMessage!, isError: _betaError),
          ],
        ],
      ),
    );
  }

  List<Widget> _betaLockedWidgets() {
    return [
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _betaCtrl,
              obscureText: true,
              enabled: !_unlocking,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _unlockBeta(),
              decoration: const InputDecoration(
                labelText: '内测密码',
                hintText: '输入内测密码解锁其他系列 App',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _unlocking ? null : _unlockBeta,
            child: Text(_unlocking ? '校验中…' : '解锁'),
          ),
        ],
      ),
    ];
  }

  List<Widget> _betaUnlockedWidgets() {
    final apps = _otherApps;
    final children = <Widget>[
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _discovering ? null : _discoverOtherApps,
              icon: _discovering
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_sync_outlined, size: 18),
              label: Text(_discovering ? '正在发现…' : '刷新其他系列 App 列表'),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: _lockBeta,
            icon: const Icon(Icons.lock_outline, size: 18),
            label: const Text('重新锁定'),
          ),
        ],
      ),
    ];
    if (_discoverError != null) {
      children.add(const SizedBox(height: 8));
      children.add(_messageBox(_discoverError!, isError: true));
    }
    if (apps != null && apps.isEmpty) {
      children.add(const SizedBox(height: 8));
      children.add(
        _messageBox(
          '云端暂时没有发现其他系列 App（目录的 update/ 下要有 {目录名}-v*.zip 才会列出）。',
          isError: false,
          color: Colors.blueGrey,
        ),
      );
    }
    if (apps != null) {
      for (final app in apps) {
        children.add(const SizedBox(height: 8));
        children.add(_buildRemoteAppItem(app));
      }
    }
    return children;
  }

  Widget _buildRemoteAppItem(RemoteApp app) {
    final key = 'remote:${app.appCode}';
    final busyHere = _busyKey == key;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  app.displayName,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                'v${app.latest.version}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1565C0),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '目录 ${app.appCode} · ${app.latest.fileName} · '
            '${_formatBytes(app.latest.sizeBytes)}',
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
          if (app.description.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              app.description,
              style: const TextStyle(fontSize: 12, height: 1.4),
            ),
          ],
          if (app.packageName.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              '包名 ${app.packageName}',
              style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              onPressed: _busyKey != null
                  ? null
                  : () => _runDownloadFlow(key, app.latest),
              icon: const Icon(Icons.download_for_offline_outlined, size: 18),
              label: Text(busyHere ? '处理中…' : '下载升级包'),
            ),
          ),
          _buildActionStatus(key),
        ],
      ),
    );
  }

  /// 下载/解压/安装阶段 + 进度条，或本次任务的成功/失败结果。
  Widget _buildActionStatus(String key) {
    final children = <Widget>[];
    if (_busyKey == key) {
      final total = _total;
      final p = _progress;
      final percent =
          p == null ? null : (p * 100).clamp(0, 100).toStringAsFixed(p >= 1 ? 0 : 1);
      children.add(const SizedBox(height: 8));
      children.add(
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: _progress,
            minHeight: 10,
            backgroundColor: Colors.grey.shade200,
          ),
        ),
      );
      children.add(const SizedBox(height: 4));
      children.add(
        Text(
          _busyStage,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
      );
      if (_busyStage.startsWith('正在下载')) {
        children.add(const SizedBox(height: 2));
        children.add(
          Text(
            '已下载 ${_formatBytes(_received)}'
            '${total != null ? ' / ${_formatBytes(total)}' : ''}'
            '${percent != null ? '（$percent%）' : ''}',
            style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
          ),
        );
      }
    }
    if (_resultKey == key && _resultMessage != null) {
      children.add(const SizedBox(height: 8));
      children.add(_messageBox(_resultMessage!, isError: _resultIsError));
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _messageBox(String text, {required bool isError, Color? color}) {
    final bg = isError ? const Color(0xFFFFEBEE) : const Color(0xFFE8F5E9);
    final fg = isError ? const Color(0xFFC62828) : (color ?? const Color(0xFF2E7D32));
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

  Widget _line(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12.5, color: Colors.blueGrey),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12.5, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

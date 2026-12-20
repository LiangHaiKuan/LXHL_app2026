import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../widgets/section_card.dart';
import '../common_services.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';
import 'anomaly_stats_models.dart';
import 'anomaly_stats_service.dart';

/// 「工厂异常统计表」独立页面（入口：更多 -> 通用基础模块 -> 工厂异常统计表，
/// 进入前需输入密码 `lxhl`）。
///
/// 流程（架构文档 §6.6）：
/// - 进入页面 GET 一次共享只读 `LXHL_anomaly_stats/config.json`；
/// - 按配置里 `surveys` 的顺序，一个问卷一张卡片：二维码 → 名称 → 链接 →
///   「复制链接」（复制二维码内容）→「浏览器打开」；
/// - 有多少个问卷就加载多少个；仅手动「刷新」，不做自动刷新 / 定时轮询；
/// - 云端失败时用上次成功的本地缓存兜底；没有缓存提示「异常统计配置暂不可用」。
class AnomalyStatsPage extends StatefulWidget {
  const AnomalyStatsPage({super.key, required this.services});

  final CommonServices services;

  @override
  State<AnomalyStatsPage> createState() => _AnomalyStatsPageState();
}

class _AnomalyStatsPageState extends State<AnomalyStatsPage> {
  AnomalyStatsService get _stats => widget.services.anomalyStats;

  bool _loading = true;
  String? _error;
  AnomalyStatsConfig? _config;
  bool _fromCache = false;
  String _status = '正在拉取云端问卷配置…';

  @override
  void initState() {
    super.initState();
    _load();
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
      if (code == 404) return '云端配置不存在（404）：LXHL_anomaly_stats/config.json';
      if (code == 429 || code == 503) return '坚果云请求过多/繁忙（$code），请稍后再试';
      return 'WebDAV 失败（$code）：${e.message}';
    }
    return '$e';
  }

  Future<void> _load() async {
    if (!_loading) {
      setState(() {
        _loading = true;
        _error = null;
        _status = '正在拉取云端问卷配置…';
      });
    } else {
      _error = null;
      _status = '正在拉取云端问卷配置…';
    }
    try {
      final cfg = await _stats.fetchConfig();
      if (!mounted) return;
      setState(() {
        _config = cfg;
        _fromCache = false;
        _loading = false;
        _error = null;
        _status = '已从云端刷新（${_clock()}，${cfg.surveys.length} 个问卷）';
      });
    } catch (e) {
      AnomalyStatsConfig? cached;
      try {
        cached = await _stats.loadCachedConfig();
      } catch (_) {
        cached = null;
      }
      if (!mounted) return;
      final fallback = _config ?? cached;
      setState(() {
        _loading = false;
        _config = fallback;
        _fromCache = fallback != null;
        if (fallback != null) {
          _status = '云端刷新失败，当前显示本地缓存内容';
          _error = '云端刷新失败：${_describeError(e)}';
        } else {
          _status = '异常统计配置暂不可用';
          _error = '异常统计配置暂不可用：${_describeError(e)}';
        }
      });
    }
  }

  Future<void> _copyLink(AnomalySurvey survey) async {
    await Clipboard.setData(ClipboardData(text: survey.url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制 ${survey.code} 链接：${survey.url}'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openLink(AnomalySurvey survey) async {
    try {
      final ok = await launchUrl(
        Uri.parse(survey.url),
        mode: LaunchMode.externalApplication,
      );
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('没有可用浏览器打开 ${survey.code} 的链接')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('打开浏览器失败：$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.services.config;
    final surveys = _config?.surveys ?? const <AnomalySurvey>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('工厂异常统计表'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            tooltip: '刷新问卷配置',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading && _config == null
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text(
                    '正在拉取云端问卷配置…',
                    style: TextStyle(fontSize: 13, color: Colors.blueGrey),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                SectionCard(
                  title: '共享只读配置',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _infoRow('云端路径', DavPaths.anomalyStatsConfig),
                      _infoRow(
                        '数据来源',
                        _fromCache ? '本地缓存（上次成功内容）' : '坚果云云端',
                      ),
                      _infoRow(
                        '云盘凭证',
                        cfg.hasDavCredentials
                            ? '已配置（${cfg.username}）'
                            : '未配置',
                      ),
                      _infoRow(
                        '问卷数量',
                        _config == null ? '—' : '${surveys.length} 个',
                      ),
                      _infoRow('同步状态', _status),
                    ],
                  ),
                ),
                if (_loading) ...[
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  _banner(_error!, isError: _config == null),
                ],
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh),
                  label: Text(_loading ? '正在刷新…' : '刷新问卷配置'),
                ),
                const SizedBox(height: 12),
                if (surveys.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(18),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFCFD8DC)),
                    ),
                    child: Text(
                      _config == null ? '暂无可显示的问卷数据' : '云端配置里还没有问卷链接',
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.blueGrey,
                      ),
                    ),
                  )
                else
                  for (var i = 0; i < surveys.length; i++) ...[
                    _SurveyCard(
                      index: i + 1,
                      survey: surveys[i],
                      onCopy: () => _copyLink(surveys[i]),
                      onOpen: () => _openLink(surveys[i]),
                    ),
                    if (i != surveys.length - 1) const SizedBox(height: 12),
                  ],
              ],
            ),
    );
  }

  Widget _banner(String text, {required bool isError}) {
    final bg = isError ? const Color(0xFFFFEBEE) : const Color(0xFFFFF3E0);
    final border = isError
        ? const Color(0xFFEF9A9A)
        : const Color(0xFFFFCC80);
    final fg = isError ? const Color(0xFFB71C1C) : const Color(0xFFE65100);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12.5, color: fg, height: 1.45),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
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
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单个问卷卡片：按顺序显示 二维码 → 名称（代号）→ 链接 → 复制 / 浏览器打开。
class _SurveyCard extends StatelessWidget {
  const _SurveyCard({
    required this.index,
    required this.survey,
    required this.onCopy,
    required this.onOpen,
  });

  final int index;
  final AnomalySurvey survey;
  final VoidCallback onCopy;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFCFD8DC)),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '第 $index 个问卷',
            style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
          ),
          const SizedBox(height: 2),
          Text(
            survey.code,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Center(
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE0E0E0)),
              ),
              child: QrImageView(
                data: survey.url,
                version: QrVersions.auto,
                size: 190,
                backgroundColor: Colors.white,
                semanticsLabel: '${survey.code} 问卷二维码',
                errorStateBuilder: (context, error) => const SizedBox(
                  width: 190,
                  height: 190,
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        '二维码生成失败，请用「复制链接」或「浏览器打开」',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SelectableText(
            survey.url,
            style: const TextStyle(
              fontSize: 12,
              color: Colors.blueGrey,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('复制链接'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.open_in_browser, size: 18),
                  label: const Text('浏览器打开'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

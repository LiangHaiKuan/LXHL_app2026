import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'debug_config.dart';

/// 更新记录页（内容默认为宿主工程的 `assets/changelog.md`，可传 [assetPath] 覆盖）。
///
/// 改那个资源文件就等于改这个页面；每次改完代码顺手加一段，
/// 以后回看就知道哪一版动了什么、为什么动。
class ChangelogPage extends StatefulWidget {
  const ChangelogPage({super.key, this.assetPath = 'assets/changelog.md'});

  final String assetPath;

  @override
  State<ChangelogPage> createState() => _ChangelogPageState();
}

class _ChangelogPageState extends State<ChangelogPage> {
  String? _md;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final String s = await rootBundle.loadString(widget.assetPath);
      if (!mounted) return;
      setState(() => _md = s);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final cfg = DebugConfig.current;
    return Scaffold(
      appBar: AppBar(title: const Text('更新记录')),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('读不到 ${widget.assetPath}\n$_error',
                    textAlign: TextAlign.center),
              ),
            )
          : _md == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: <Widget>[
                    Text(
                      '当前版本 v${cfg.appVersion} · 构建 ${cfg.buildTag}',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.outline,
                      ),
                    ),
                    const SizedBox(height: 4),
                    ..._render(theme, _md!),
                  ],
                ),
    );
  }

  /// 够用就好的 markdown 渲染：`##` 版本、`###` 小节、`-` 条目，其余当正文。
  List<Widget> _render(ThemeData theme, String md) {
    final List<Widget> out = <Widget>[];
    for (final String raw in md.split('\n')) {
      final String line = raw.trimRight();
      if (line.startsWith('<!--')) continue;
      if (line.trim().isEmpty) {
        out.add(const SizedBox(height: 6));
        continue;
      }
      if (line.startsWith('## ')) {
        out.add(Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Row(
            children: <Widget>[
              Container(
                width: 4,
                height: 16,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _plain(line.substring(3)),
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ));
        continue;
      }
      if (line.startsWith('### ')) {
        out.add(Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 2),
          child: Text(
            _plain(line.substring(4)),
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ));
        continue;
      }
      if (line.startsWith('- ') || line.startsWith('* ')) {
        out.add(Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outline,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  _plain(line.substring(2)),
                  style: const TextStyle(fontSize: 13, height: 1.55),
                ),
              ),
            ],
          ),
        ));
        continue;
      }
      if (line.startsWith('# ')) continue; // 一级标题由 AppBar 顶替
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(_plain(line),
            style: const TextStyle(fontSize: 13, height: 1.55)),
      ));
    }
    return out;
  }

  /// 去掉行内的 markdown 记号，省得显示出来一堆星号反引号。
  String _plain(String s) =>
      s.replaceAll('**', '').replaceAll('`', '').replaceAll('* ', '');
}

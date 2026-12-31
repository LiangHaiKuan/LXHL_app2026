import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'log_bus.dart';
import 'log_server.dart';

/// App 内日志页 —— 手机自己就能看，不需要电脑。
///
/// 有几个细节是踩过坑才加上的：
/// - 只在「已经在最底部」时才自动跟随，你往上翻着看历史，不会被新日志顶走；
/// - 往上翻之后就出现「回到最新」的浮动按钮；
/// - 最多留 3000 行，超过丢掉最老的（手机内存有限，日志不该无限长）。
class LogPage extends StatefulWidget {
  const LogPage({super.key});

  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage> {
  static const int _maxLines = 3000;
  static const TextStyle _mono = TextStyle(
    fontFamily: 'monospace',
    fontSize: 12.5,
    height: 1.35,
  );

  final ScrollController _scroll = ScrollController();
  final List<LogEntry> _entries = <LogEntry>[];

  StreamSubscription<LogEntry>? _sub;
  LogLevel? _level;
  String _query = '';
  bool _follow = true;

  @override
  void initState() {
    super.initState();
    _entries.addAll(LogBus.instance.snapshot(_maxLines));
    _sub = LogBus.instance.stream.listen(_onEntry);
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onEntry(LogEntry e) {
    if (!mounted) return;
    setState(() {
      _entries.add(e);
      if (_entries.length > _maxLines) {
        _entries.removeRange(0, _entries.length - _maxLines);
      }
    });
    if (_follow) _toBottom();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final atBottom = (pos.maxScrollExtent - pos.pixels) < 48;
    if (atBottom != _follow) {
      setState(() => _follow = atBottom);
    }
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  bool _pass(LogEntry e) {
    if (_level != null && e.level != _level) return false;
    final q = _query.toLowerCase();
    if (q.isEmpty) return true;
    return e.message.toLowerCase().contains(q) ||
        e.tag.toLowerCase().contains(q);
  }

  Future<void> _copy(List<LogEntry> list) async {
    await Clipboard.setData(
      ClipboardData(text: list.map((e) => e.toLine()).join('\n')),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制 ${list.length} 行')),
    );
  }

  void _clear() {
    LogBus.instance.clear();
    setState(_entries.clear);
  }

  Color _levelColor(ThemeData t, LogLevel l) {
    return switch (l) {
      LogLevel.verbose => t.colorScheme.outlineVariant,
      LogLevel.debug => t.colorScheme.outline,
      LogLevel.info => t.colorScheme.primary,
      LogLevel.warn => const Color(0xFFB26A00),
      LogLevel.error => t.colorScheme.error,
      LogLevel.fatal => const Color(0xFFB3261E),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final list = _entries.where(_pass).toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: Text('日志（${list.length}/${_entries.length}）'),
        actions: <Widget>[
          IconButton(
            tooltip: '复制当前筛选结果',
            icon: const Icon(Icons.copy_all_outlined),
            onPressed: () => _copy(list),
          ),
          IconButton(
            tooltip: '清空',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _clear,
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          _statusBar(theme),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Text(
                      '还没有日志',
                      style: TextStyle(color: theme.colorScheme.outline),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    itemCount: list.length,
                    itemBuilder: (BuildContext context, int i) {
                      final e = list[i];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1.5),
                        child: Text.rich(
                          TextSpan(
                            children: <InlineSpan>[
                              TextSpan(
                                text: e.hms,
                                style: _mono.copyWith(
                                  color: theme.colorScheme.outline,
                                ),
                              ),
                              TextSpan(
                                text: '  ${e.level.letter}/${e.tag}  ',
                                style: _mono.copyWith(
                                  color: _levelColor(theme, e.level),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              TextSpan(text: e.message, style: _mono),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          _filterBar(theme),
        ],
      ),
      floatingActionButton: _follow
          ? null
          : FloatingActionButton.small(
              tooltip: '回到最新',
              onPressed: () {
                setState(() => _follow = true);
                _toBottom();
              },
              child: const Icon(Icons.arrow_downward),
            ),
    );
  }

  Widget _statusBar(ThemeData theme) {
    final s = LogServer.instance;
    final ok = s.running;
    final color = ok ? const Color(0xFF1B7F3B) : theme.colorScheme.outline;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: ok
          ? const Color(0xFF1B7F3B).withOpacity(0.08)
          : theme.colorScheme.surfaceContainerHighest,
      child: Row(
        children: <Widget>[
          Icon(ok ? Icons.wifi_tethering : Icons.wifi_tethering_off,
              size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              ok ? '通道 ${s.address}｜${s.clientCount} 台电脑' : '通道未启动',
              style: TextStyle(fontSize: 12, color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterBar(ThemeData theme) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: <Widget>[
                  _chip('全部', null),
                  _chip('V', LogLevel.verbose),
                  _chip('D', LogLevel.debug),
                  _chip('I', LogLevel.info),
                  _chip('W', LogLevel.warn),
                  _chip('E', LogLevel.error),
                  _chip('F', LogLevel.fatal),
                ],
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 40,
              child: TextField(
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '过滤关键字（tag 或内容）',
                  prefixIcon: Icon(Icons.search, size: 18),
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                ),
                onChanged: (String v) => setState(() => _query = v.trim()),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, LogLevel? lv) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: _level == lv,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => setState(() => _level = lv),
      ),
    );
  }
}

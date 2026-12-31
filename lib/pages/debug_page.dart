import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/env.dart';
import '../debug/click_tracer.dart';
import '../debug/crash_store.dart';
import '../debug/heartbeat.dart';
import '../debug/locator.dart';
import '../debug/log_bus.dart';
import '../debug/log_page.dart';
import '../debug/log_server.dart';
import 'changelog_page.dart';
import 'help_page.dart';
import 'selftest_page.dart';

/// 调试页：从首页右上角「⋮ → 调试」进来。
///
/// 一屏看清「通道通不通」，其余全部收成列表项，不占业务界面。
class DebugPage extends StatefulWidget {
  const DebugPage({super.key});

  @override
  State<DebugPage> createState() => _DebugPageState();
}

class _DebugPageState extends State<DebugPage> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    L.i('UI', '调试页已打开');
    _tick = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _copyAddress() async {
    final LogServer s = LogServer.instance;
    await Clipboard.setData(ClipboardData(text: s.address));
    if (!mounted) return;
    _toast('已复制 ${s.address}，可粘给电脑端日志工具或手动填写');
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? last = WidgetLocator.instance.lastReport;

    return Scaffold(
      appBar: AppBar(title: const Text('调试')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: <Widget>[
          _channelCard(theme),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                ListTile(
                  leading: const Icon(Icons.terminal_outlined),
                  title: const Text('打开日志'),
                  subtitle: const Text('手机上看全部日志，可筛选、复制'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const LogPage()),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: const Text('运行自检'),
                  subtitle: const Text('逐项定位：网络 / 端口 / 广播 / 存储 / 时钟'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const SelfTestPage()),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.history),
                  title: const Text('更新记录'),
                  subtitle: const Text('这个项目每个版本改了什么'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => const ChangelogPage()),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.help_outline),
                  title: const Text('使用说明'),
                  subtitle: const Text('电脑端怎么连日志、连不上按什么顺序查'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const HelpPage()),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                SwitchListTile(
                  secondary: const Icon(Icons.favorite_border),
                  title: const Text('心跳日志（每秒一条）'),
                  subtitle: Text(
                    Heartbeat.instance.running
                        ? '在跑 · ${Heartbeat.instance.count} 条 · 已跑 ${Heartbeat.instance.uptime}'
                        : '已暂停',
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: Heartbeat.instance.running,
                  onChanged: (_) {
                    Heartbeat.instance.toggle();
                    setState(() {});
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.ads_click),
                  title: const Text('点击日志（每点一下打一行）'),
                  subtitle: const Text(
                    '点哪个按钮就冒一行 CLICK，告诉你走到哪一步了',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: ClickTracer.instance.enabled,
                  onChanged: (bool v) {
                    ClickTracer.instance.enabled = v;
                    L.i('CLICK', v ? '点击日志已打开' : '点击日志已关闭');
                    setState(() {});
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.touch_app_outlined),
                  title: const Text('长按定位'),
                  subtitle: const Text(
                    '按住 3 秒复制文字 · 按住 5 秒输出控件位置',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: WidgetLocator.instance.enabled,
                  onChanged: (bool v) async {
                    await WidgetLocator.instance.setEnabled(v);
                    if (mounted) setState(() {});
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.tune),
                  title: const Text('长按 5 秒输出什么'),
                  subtitle: Text(
                    WidgetLocator.instance.verbosity == LocateVerbosity.detail
                        ? '详细版：控件链 + 尺寸 + 源码位置（给 AI 用）'
                        : '精简版：一行「点击 某某按钮」（自己看）',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: SegmentedButton<LocateVerbosity>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: const <ButtonSegment<LocateVerbosity>>[
                      ButtonSegment<LocateVerbosity>(
                        value: LocateVerbosity.simple,
                        label: Text('精简'),
                      ),
                      ButtonSegment<LocateVerbosity>(
                        value: LocateVerbosity.detail,
                        label: Text('详细'),
                      ),
                    ],
                    selected: <LocateVerbosity>{
                      WidgetLocator.instance.verbosity
                    },
                    onSelectionChanged: (Set<LocateVerbosity> s) async {
                      await WidgetLocator.instance.setVerbosity(s.first);
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.bolt_outlined),
                  title: const Text('写一条测试日志'),
                  subtitle: const Text('手动打个点，看「手机 → 电脑」这条路'),
                  onTap: () {
                    L.i('TEST', '测试日志 ${DateTime.now().toIso8601String()}');
                    _toast('已写入，去日志页 / 电脑端看看');
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (last != null && last.isNotEmpty) ...<Widget>[
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Icon(Icons.my_location, size: 18),
                        const SizedBox(width: 8),
                        const Text('最近一次长按定位',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        const Spacer(),
                        IconButton(
                          tooltip: '再复制一次',
                          icon: const Icon(Icons.copy, size: 18),
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: last));
                            if (!mounted) return;
                            _toast('已复制');
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      last.trim(),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          _footer(theme),
        ],
      ),
    );
  }

  // ──────────────────────── 通道状态 ────────────────────────

  Widget _channelCard(ThemeData theme) {
    final LogServer s = LogServer.instance;
    final bool ok = s.running;
    final DateTime? beacon = s.beaconAt;
    final bool beaconOk =
        beacon != null && DateTime.now().difference(beacon).inSeconds < 10;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  ok ? Icons.wifi_tethering : Icons.wifi_tethering_off,
                  color: ok ? const Color(0xFF1B7F3B) : theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Text(
                  ok ? '日志通道运行中' : '日志通道已关闭',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: ok ? _copyAddress : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: SelectableText(
                        ok ? s.address : '— 未启动 —',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    if (ok) const Icon(Icons.copy, size: 18),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: <Widget>[
                _kv('电脑连接数', '${s.clientCount}'),
                _kv('UDP 广播', beaconOk ? '正常' : '未发出'),
                _kv('缓冲行数', '${LogBus.instance.count}'),
                _kv('心跳',
                    Heartbeat.instance.running ? '#${Heartbeat.instance.count}' : '已暂停'),
              ],
            ),
            if (!ok)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '通道没开时，手机上还能看日志，但电脑收不到。',
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
                ),
              ),
            if (ok && s.ip == null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '没拿到局域网 IP：手机没连 WiFi？',
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text('$k ', style: const TextStyle(fontSize: 12, color: Colors.grey)),
        Text(v,
            style:
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _footer(ThemeData theme) {
    return Column(
      children: <Widget>[
        Text(
          'v${Env.version} · 构建 ${Env.buildTag} · 分支 ${Env.branch} · ${Env.modeName}',
          style: TextStyle(fontSize: 11, color: theme.colorScheme.outline),
        ),
        const SizedBox(height: 4),
        Text(
          '${Env.appId} · ${Env.deviceName}',
          style: TextStyle(fontSize: 11, color: theme.colorScheme.outline),
        ),
        const SizedBox(height: 8),
        // 崩溃落盘的位置：出问题时这里能直接看到文件的落点
        InkWell(
          onTap: () {
            final String? loc = CrashStore.instance.location;
            if (loc == null) {
              _toast('还没拿到应用目录');
              return;
            }
            Clipboard.setData(ClipboardData(text: loc));
            _toast('路径已复制：$loc');
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
            child: Text(
              '崩溃现场: ${CrashStore.instance.location ?? '不可用'}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10,
                color: theme.colorScheme.outline,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

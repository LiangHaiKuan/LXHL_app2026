import 'dart:io';

import 'package:flutter/material.dart';

import 'debug_config.dart';
import 'log_bus.dart';
import 'log_server.dart';

/// 一项检查结果。
class CheckItem {
  const CheckItem(this.name, this.ok, this.detail);

  final String name;
  final bool ok;
  final String detail;
}

/// 自检页 —— 「定位工程」的骨架。
///
/// 每加一个新功能，就往这里加一条检查：能让手机**自己**回答
/// 「到底哪一层坏了」，而不是靠猜、靠插拔数据线。
///
/// 现有检查都是真跑的，不是装样子：端口回连是真的连一次，
/// 存储是真的写一个文件再读回来。
class SelfTestPage extends StatefulWidget {
  const SelfTestPage({super.key});

  @override
  State<SelfTestPage> createState() => _SelfTestPageState();
}

class _SelfTestPageState extends State<SelfTestPage> {
  List<CheckItem> _items = <CheckItem>[];
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _items = <CheckItem>[];
    });

    final out = <CheckItem>[];

    // 1) 系统与时间
    try {
      final now = DateTime.now();
      out.add(CheckItem(
        '系统与时间',
        true,
        '${Platform.operatingSystem} · ${now.toIso8601String()} · 时区 ${now.timeZoneName}',
      ));
    } catch (e) {
      out.add(CheckItem('系统与时间', false, '$e'));
    }

    // 2) 日志总线：写一条再读回来
    try {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      L.i('SELFTEST', '自检写入 $stamp');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final hit = LogBus.instance
          .snapshot(60)
          .any((LogEntry e) => e.tag == 'SELFTEST' && e.message.contains('$stamp'));
      out.add(CheckItem(
        '日志总线',
        hit,
        hit ? '写入 / 读回正常，缓冲 ${LogBus.instance.count} 行' : '写进去了读不回来',
      ));
    } catch (e) {
      out.add(CheckItem('日志总线', false, '$e'));
    }

    // 3) 局域网 IP
    final server = LogServer.instance;
    final ip = server.ip;
    out.add(CheckItem(
      '局域网 IP',
      ip != null,
      ip ?? '没拿到：手机没连 WiFi？或只开了移动数据',
    ));

    // 4) 端口监听
    out.add(CheckItem(
      '日志端口',
      server.running,
      server.running
          ? 'TCP 0.0.0.0:${server.port} 监听中'
          : '没在监听（通道关了，或端口被别的 App 占用）',
    ));

    // 5) 端口回连：真的连一次自己，验证不是只绑在 127.0.0.1 上
    try {
      if (!server.running || ip == null) {
        out.add(const CheckItem('端口回连', false, '通道没起来，跳过'));
      } else {
        final sock = await Socket.connect(
          ip,
          server.port,
          timeout: const Duration(seconds: 2),
        );
        sock.destroy();
        out.add(CheckItem('端口回连', true, '从 $ip:${server.port} 能连上自己，绑定正常'));
      }
    } catch (e) {
      out.add(CheckItem('端口回连', false, '$e（可能是系统限制或端口冲突）'));
    }

    // 6) UDP 广播
    final beacon = server.beaconAt;
    final beaconOk =
        beacon != null && DateTime.now().difference(beacon).inSeconds < 8;
    out.add(CheckItem(
      'UDP 广播',
      beaconOk,
      beaconOk
          ? '最近一次 ${beacon.toIso8601String()}（电脑靠它自动发现手机）'
          : '没发出去：路由器开了「AP 隔离」，或系统限制广播',
    ));

    // 7) 存储读写
    try {
      final dir = Directory.systemTemp;
      final f = File('${dir.path}${Platform.pathSeparator}lhk_selftest.txt');
      await f.writeAsString('ok ${DateTime.now().toIso8601String()}');
      final back = await f.readAsString();
      await f.delete();
      out.add(CheckItem('可写存储', back.startsWith('ok'), '${dir.path} 读写正常'));
    } catch (e) {
      out.add(CheckItem('可写存储', false, '$e'));
    }

    // 8) 时钟合理性
    final year = DateTime.now().year;
    out.add(CheckItem(
      '时钟',
      year >= 2024 && year <= 2100,
      '${DateTime.now().toIso8601String()}（时间不对会让日志对不上、TLS 失败）',
    ));

    // 9) 编译信息（排查「装了新包但行为没变」）
    final cfg = DebugConfig.current;
    out.add(CheckItem(
      '编译信息',
      true,
      '${cfg.appId} v${cfg.appVersion} · 构建 ${cfg.buildTag} · 分支 ${cfg.branch} · ${cfg.modeName}',
    ));

    L.i('SELFTEST', '自检完成：${out.where((e) => !e.ok).length} 项异常 / 共 ${out.length} 项');

    if (!mounted) return;
    setState(() {
      _items = out;
      _running = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bad = _items.where((CheckItem e) => !e.ok).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('自检'),
        actions: <Widget>[
          IconButton(
            tooltip: '重新检查',
            icon: const Icon(Icons.refresh),
            onPressed: _running ? null : _run,
          ),
        ],
      ),
      body: _running
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: bad == 0
                        ? const Color.fromRGBO(27, 127, 59, 0.08)
                        : theme.colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        bad == 0 ? Icons.verified : Icons.report_problem,
                        color: bad == 0
                            ? const Color(0xFF1B7F3B)
                            : theme.colorScheme.error,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          bad == 0
                              ? '全部通过（${_items.length} 项）'
                              : '$bad 项异常 / 共 ${_items.length} 项',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                ..._items.map((CheckItem e) => Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(
                          e.ok ? Icons.check_circle : Icons.error,
                          color: e.ok
                              ? const Color(0xFF1B7F3B)
                              : theme.colorScheme.error,
                          size: 22,
                        ),
                        title: Text(
                          e.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          e.detail,
                          style: const TextStyle(fontSize: 12),
                        ),
                        dense: true,
                      ),
                    )),
                const SizedBox(height: 8),
                Text(
                  '提示：自检结果同时会写进日志，电脑端也看得到。',
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ),
    );
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'debug_config.dart';
import 'log_bus.dart';

/// 日志服务：**手机当服务端，电脑连进来收日志**。
///
/// 两条腿：
/// - TCP 47820（占用就 47821、47822…）—— 传日志本体。有连接、有顺序、不丢包。
/// - UDP 47821 —— 每 3 秒广播一次「我在 192.168.x.x:实际端口」。
///
/// 为什么日志本体不走 UDP：UDP 无连接、不重传，网络一忙就丢包乱序，
/// 调试最怕「丢的正好是报错那一行」。所以 UDP 只负责让电脑**找到**手机，
/// 找到之后一切数据走 TCP。
///
/// 为什么手机做服务端：电脑不用知道手机 IP 也能连（靠广播发现），
/// 手机也不用知道电脑 IP。**换手机、换电脑、换网段都不用改代码**，
/// 只要还在同一个路由器下就能自己找回来。
class LogServer {
  LogServer._();

  static final LogServer instance = LogServer._();

  /// 模块自己的配置，跟宿主项目无关。
  DebugConfig get _cfg => DebugConfig.current;

  ServerSocket? _server;
  RawDatagramSocket? _udp;
  Timer? _beaconTimer;

  final List<Socket> _clients = <Socket>[];
  final Map<Socket, StreamSubscription<LogEntry>> _subs =
      <Socket, StreamSubscription<LogEntry>>{};

  String? _ip;
  DateTime? _beaconAt;
  int _beaconCount = 0;
  int _port = DebugConfig.current.logPortBase;

  bool get running => _server != null;
  int get port => _port;
  int get clientCount => _clients.length;
  String? get ip => _ip;
  int get beaconCount => _beaconCount;

  /// 最近一次广播成功的时间（自检用）。
  DateTime? get beaconAt => _beaconAt;

  String get address => '${_ip ?? '未联网'}:$_port';

  Future<void> start() async {
    if (_server != null) return;

    // 端口不写死：从基准往上找第一个能用的，找到哪个广播哪个
    Object? lastErr;
    for (int i = 0; i < _cfg.logPortCount; i++) {
      final int p = _cfg.logPortBase + i;
      try {
        _server = await ServerSocket.bind(
          InternetAddress.anyIPv4,
          p,
          shared: true,
        );
        _port = p;
        if (i > 0) {
          L.w('NET', '端口 ${_cfg.logPortBase} 被占用，自动改用 $p（电脑端会跟着走）');
        }
        break;
      } catch (e) {
        lastErr = e;
      }
    }
    if (_server == null) {
      L.e(
        'NET',
        '端口 ${_cfg.logPortBase}~${_cfg.logPortBase + _cfg.logPortCount - 1} '
        '全部绑定失败（被别的程序占满了？）：$lastErr',
      );
      return;
    }

    _ip = await _localIp();
    _server!.listen(
      _onClient,
      onError: (Object e) => L.w('NET', 'accept 异常：$e'),
    );

    await _startBeacon();

    L.i('NET', '日志通道已启动 → $address');
    if (_ip == null) {
      L.w('NET', '没拿到局域网 IP：手机 WiFi 没连上？');
    }
  }

  Future<void> stop() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;

    final List<Socket> keys = _subs.keys.toList();
    for (final Socket k in keys) {
      final StreamSubscription<LogEntry>? sub = _subs.remove(k);
      await sub?.cancel();
    }

    for (final Socket c in List<Socket>.from(_clients)) {
      try {
        await c.close();
      } catch (_) {}
    }
    _clients.clear();

    _udp?.close();
    _udp = null;

    await _server?.close();
    _server = null;

    L.i('NET', '日志通道已停止');
  }

  // ─────────────────────── TCP：新客户端 ───────────────────────

  void _onClient(Socket sock) {
    _clients.add(sock);

    // 1) 先发「我是谁」+ 历史，这样电脑一连上就能看到崩溃前的现场
    try {
      final String info = jsonEncode(<String, Object?>{
        'app': _cfg.appId,
        'name': _cfg.appName,
        'ver': _cfg.appVersion,
        'build': _cfg.buildTag,
        'branch': _cfg.branch,
        'mode': _cfg.modeName,
        'dev': _cfg.deviceLabel,
        'ip': _ip,
        'port': _port,
      });
      final List<LogEntry> hist = LogBus.instance.snapshot();
      final StringBuffer head = StringBuffer()
        ..write('#HELLO $info\r\n')
        ..write('#HIST ${hist.length}\r\n');
      sock.add(utf8.encode(head.toString()));
      for (final LogEntry e in hist) {
        sock.add(utf8.encode('${e.toLine()}\r\n'));
      }
    } catch (e) {
      L.w('NET', '推送历史失败：$e');
    }

    // 2) 实时推
    final StreamSubscription<LogEntry> sub =
        LogBus.instance.stream.listen((LogEntry e) {
      try {
        sock.add(utf8.encode('${e.toLine()}\r\n'));
      } catch (_) {
        _drop(sock);
      }
    });
    _subs[sock] = sub;

    // 3) 电脑发过来的指令（PING / CLEAR / SELFTEST）
    sock.listen(
      (List<int> data) => _onCommand(sock, data),
      onDone: () => _drop(sock),
      onError: (Object _) => _drop(sock),
      cancelOnError: true,
    );

    String from = '?';
    try {
      from = sock.remoteAddress.address;
    } catch (_) {}
    L.i('NET', '电脑连进来了：$from（当前 ${_clients.length} 个客户端）');
  }

  void _drop(Socket sock) {
    if (!_clients.remove(sock)) return;
    _subs.remove(sock)?.cancel();
    try {
      sock.destroy();
    } catch (_) {}
    L.i('NET', '客户端断开（当前 ${_clients.length} 个客户端）');
  }

  void _onCommand(Socket sock, List<int> data) {
    final String text = utf8.decode(data, allowMalformed: true).trim().toUpperCase();
    if (text.isEmpty) return;
    if (text == 'PING') {
      try {
        sock.add(utf8.encode('#PONG\r\n'));
      } catch (_) {}
    } else if (text == 'CLEAR') {
      LogBus.instance.clear();
      L.i('NET', '电脑端清空了日志缓冲');
    } else if (text == 'SELFTEST') {
      L.i('SELFTEST', '电脑端要求自检（请到手机点「自检」）');
    }
  }

  // ─────────────────────── UDP：广播发现 ───────────────────────

  /// 广播打三个地方，任何一个能通电脑就找得到：
  /// 1. 255.255.255.255（全网广播，有些路由器会拦）
  /// 2. 本网段的 xxx.xxx.xxx.255（定向广播，通常能过）
  /// 3. BEACON_HOSTS 里手填的 IP（最保险，适合禁广播的网络）
  List<InternetAddress> _beaconTargets() {
    final List<InternetAddress> out = <InternetAddress>[];
    void add(String s) {
      try {
        final InternetAddress a = InternetAddress(s);
        if (!out.any((InternetAddress x) => x.address == a.address)) {
          out.add(a);
        }
      } catch (_) {}
    }

    add('255.255.255.255');
    final String? ip = _ip;
    if (ip != null) {
      final List<String> p = ip.split('.');
      if (p.length == 4) add('${p[0]}.${p[1]}.${p[2]}.255');
    }
    for (final String h in _cfg.beaconHosts) {
      add(h);
    }
    return out;
  }

  Future<void> _startBeacon() async {
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _udp!.broadcastEnabled = true;
    } catch (e) {
      L.w('NET', 'UDP 广播不可用（不影响 TCP 收日志）：$e');
      return;
    }

    final List<InternetAddress> targets = _beaconTargets();
    L.i('NET', '广播目标：${targets.map((InternetAddress a) => a.address).join(' / ')}');

    void tick() {
      final RawDatagramSocket? udp = _udp;
      if (udp == null) return;
      final List<int> payload = utf8.encode(jsonEncode(<String, Object?>{
        'magic': 'LHKLOG1',
        'app': _cfg.appId,
        'name': _cfg.appName,
        'ver': _cfg.appVersion,
        'build': _cfg.buildTag,
        'branch': _cfg.branch,
        'dev': _cfg.deviceLabel,
        'ip': _ip,
        'port': _port,
        'seq': _beaconCount + 1,
      }));
      bool any = false;
      for (final InternetAddress t in targets) {
        try {
          udp.send(payload, t, _cfg.beaconPort);
          any = true;
        } catch (_) {
          // 单个目标失败不算错
        }
      }
      if (any) {
        _beaconCount++;
        _beaconAt = DateTime.now();
      }
    }

    tick();
    _beaconTimer = Timer.periodic(const Duration(seconds: 3), (_) => tick());
  }

  // ─────────────────────── 本机局域网 IP ───────────────────────

  Future<String?> _localIp() async {
    try {
      final List<NetworkInterface> nis = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      String? fallback;
      for (final NetworkInterface ni in nis) {
        for (final InternetAddress a in ni.addresses) {
          final String s = a.address;
          if (s.startsWith('192.168.')) return s;
          if (s.startsWith('10.')) return s;
          if (s.startsWith('172.')) {
            final List<String> parts = s.split('.');
            final int second =
                parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
            if (second >= 16 && second <= 31) return s;
          }
          fallback ??= s;
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }
}

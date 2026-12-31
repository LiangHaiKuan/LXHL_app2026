import 'dart:async';

import 'log_bus.dart';
import 'log_server.dart';

/// 心跳。
///
/// 每秒往日志总线里塞一条，用来证明「这条链路是活的」：
/// 界面上能看到计数器在跳、电脑端能看到日志一行一行往下滚。
/// 排查时最怕的就是「一片安静」——分不清是程序卡死了、还是它在等数据、
/// 还是电脑根本没连上。有心跳就一眼看穿。
///
/// 用 D（debug）级别，不抢真正信息的眼球；App 内日志页默认全都显示。
class Heartbeat {
  Heartbeat._();

  static final Heartbeat instance = Heartbeat._();

  Timer? _timer;
  int _count = 0;
  DateTime? _startedAt;

  bool get running => _timer != null;
  int get count => _count;

  String get uptime {
    final s = _startedAt;
    if (s == null) return '—';
    final d = DateTime.now().difference(s);
    if (d.inMinutes > 0) {
      return '${d.inMinutes}分${(d.inSeconds % 60).toString().padLeft(2, '0')}秒';
    }
    return '${d.inSeconds}秒';
  }

  void start({Duration period = const Duration(seconds: 1)}) {
    if (_timer != null) return;
    _startedAt = DateTime.now();
    _count = 0;
    L.i('HB', '心跳开始：每 ${period.inMilliseconds} 毫秒一条');
    _timer = Timer.periodic(period, (_) => _beat());
  }

  void stop() {
    if (_timer == null) return;
    _timer!.cancel();
    _timer = null;
    L.w('HB', '心跳已暂停（共 $_count 次）');
  }

  void toggle() {
    if (running) {
      stop();
    } else {
      start();
    }
  }

  void _beat() {
    _count++;
    final s = LogServer.instance;
    L.d(
      'HB',
      '#$_count · 已跑 $uptime · 通道 ${s.running ? s.address : "关"} · '
      '电脑 ${s.clientCount} 台 · 缓冲 ${LogBus.instance.count} 行',
    );
  }
}

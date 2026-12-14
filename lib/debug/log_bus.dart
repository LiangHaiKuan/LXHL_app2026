import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'dart:ui' show PlatformDispatcher;

/// 日志级别。顺序即严重程度（从最啰嗦到最严重）。
///
/// 和 Android logcat 的六级对齐，这样两边的心智模型一致：
///
/// | 级别 | 字母 | 什么时候用 |
/// |---|---|---|
/// | verbose | V | 比 debug 还细。逐帧、逐字节这种。平时不开 |
/// | debug   | D | 程序内部状态。「进到哪个分支了」「变量是多少」 |
/// | info    | I | 正常流程。「点了按钮」「连上了」「校准完成」 |
/// | warn    | W | 还能跑，但可能有问题。「重试第 2 次」「值为空用默认代替」 |
/// | error   | E | 这一步失败了。「打开麦克风失败」 |
/// | fatal   | F | 整个 App 要挂了。「初始化彻底失败，无法继续」 |
enum LogLevel {
  verbose('V'),
  debug('D'),
  info('I'),
  warn('W'),
  error('E'),
  fatal('F');

  const LogLevel(this.letter);

  /// 单字母，落盘/传输时用。
  final String letter;

  /// 按字母反查。未知字母一律当 info，不会因为解析失败丢日志。
  static LogLevel fromLetter(String s) {
    final String up = s.toUpperCase();
    for (final LogLevel l in LogLevel.values) {
      if (l.letter == up) return l;
    }
    return LogLevel.info;
  }
}

/// 一条日志。
class LogEntry {
  LogEntry(this.time, this.level, this.tag, this.message);

  final DateTime time;
  final LogLevel level;
  final String tag;
  final String message;

  /// `11:35:48.123`（毫秒级，排查时序问题够用）
  String get hms {
    String two(int v) => v.toString().padLeft(2, '0');
    final ms = time.millisecond.toString().padLeft(3, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.$ms';
  }

  /// 单行文本：`11:35:48.123 I/NET 日志服务已启动 → 192.168.1.23:47820`
  String toLine() => '$hms ${level.letter}/$tag $message';
}

/// 全局日志总线。
///
/// 三件事：
/// 1. 收 —— App 里所有 `L.i/L.w/L.e`、`debugPrint`、未捕获异常都进这里；
/// 2. 存 —— 环形缓冲，超过 [capacity] 自动丢最老的（不会把手机内存吃光）；
/// 3. 发 —— 通过 [stream] 广播给「App 内日志页」和「TCP 日志服务」。
///
/// 为什么不直接 print：print 只能输出到系统控制台，要 adb 才看得到。
/// 走总线之后，同一条日志在手机屏幕上、电脑上都能看到，而且断线重连
/// 还能补发历史。
class LogBus {
  LogBus._({this.capacity = 3000});

  static final LogBus instance = LogBus._();

  /// 最多留多少行。
  final int capacity;

  final ListQueue<LogEntry> _ring = ListQueue<LogEntry>();
  final StreamController<LogEntry> _out = StreamController<LogEntry>.broadcast();

  /// 临时静音（比如批量灌历史时不希望触发 UI 刷新）。
  bool muted = false;

  Stream<LogEntry> get stream => _out.stream;

  int get count => _ring.length;

  void add(LogLevel level, String tag, Object? message) {
    final entry = LogEntry(DateTime.now(), level, tag, '$message');
    _ring.addLast(entry);
    while (_ring.length > capacity) {
      _ring.removeFirst();
    }
    if (!muted && !_out.isClosed) {
      _out.add(entry);
    }
  }

  /// 最近日志快照。[max] > 0 时只取最后 max 行。
  List<LogEntry> snapshot([int max = 0]) {
    final list = _ring.toList(growable: false);
    if (max > 0 && list.length > max) {
      return list.sublist(list.length - max);
    }
    return list;
  }

  void clear() => _ring.clear();
}

/// 打日志的快捷方式：`L.i('NET', '连上了')`。
///
/// 用 3~6 个大写字母做 tag，电脑端能按 tag 一眼看出是哪块在说话：
/// BOOT 启动 / NET 网络 / UI 界面 / AUDIO 音频 / DATA 数据 / ERR 错误
///
/// 六级，从最啰嗦到最严重：`v` `d` `i` `w` `e` `f`
///
/// ```dart
/// L.v('FRAME', '第 $n 帧，耗时 ${ms}ms');   // 太细，平时不开
/// L.d('CALC', '进入 量程 2 分支');
/// L.i('UI',   '点击 开始校准');
/// L.w('NET',  '第 2 次重试连接');
/// L.e('AUDIO','打开录音失败', e, st);        // 带异常和堆栈
/// L.f('BOOT', '数据库初始化失败，App 无法继续');
/// ```
class L {
  const L._();

  /// 最细的追踪。默认不显示，排查"到底走到哪一步"时才临时加。
  static void v(String tag, Object? msg) =>
      LogBus.instance.add(LogLevel.verbose, tag, msg);

  static void d(String tag, Object? msg) =>
      LogBus.instance.add(LogLevel.debug, tag, msg);

  static void i(String tag, Object? msg) =>
      LogBus.instance.add(LogLevel.info, tag, msg);

  static void w(String tag, Object? msg) =>
      LogBus.instance.add(LogLevel.warn, tag, msg);

  static void e(String tag, Object? msg, [Object? error, StackTrace? stack]) {
    if (error == null && stack == null) {
      LogBus.instance.add(LogLevel.error, tag, msg);
      return;
    }
    final buf = StringBuffer('$msg');
    if (error != null) buf.write(' | $error');
    if (stack != null) buf.write('\n$stack');
    LogBus.instance.add(LogLevel.error, tag, buf.toString());
  }

  /// 致命：程序要挂了，用户会看到白屏或闪退。
  ///
  /// 除了打日志，还会**落盘**（crash_store 会额外存一份快照），
  /// 所以下次启动能看到这次死在哪。
  static void f(String tag, Object? msg, [Object? error, StackTrace? stack]) {
    final buf = StringBuffer('$msg');
    if (error != null) buf.write(' | $error');
    if (stack != null) buf.write('\n$stack');
    LogBus.instance.add(LogLevel.fatal, tag, buf.toString());
  }
}

/// 把 Flutter/Dart 的默认出口全部接到 [LogBus]。
///
/// 必须在 `runApp` 之前调用一次。**重复调用是安全的**（第二次直接返回），
/// 否则 `debugPrint` 会被一层层套娃，同一条日志打两遍。
void installGlobalCapture() {
  if (_captureInstalled) return;
  _captureInstalled = true;

  // 1) debugPrint —— 包括框架自己的 debug 输出
  final DebugPrintCallback original = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    original(message, wrapWidth: wrapWidth);
    if (message != null && message.isNotEmpty) {
      LogBus.instance.add(LogLevel.info, 'print', message);
    }
  };

  // 2) Widget 构建/布局/绘制异常（红屏背后那只手）
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    LogBus.instance.add(LogLevel.error, 'widget',
        '${details.exceptionAsString()}${details.context == null ? '' : '\n上下文: ${details.context}'}');
    final stack = details.stack;
    if (stack != null) {
      LogBus.instance.add(LogLevel.error, 'widget', '$stack');
    }
  };

  // 3) 异步未捕获异常（Future 里抛的、Timer 里抛的）
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    LogBus.instance.add(LogLevel.error, 'zone', '$error\n$stack');
    return true; // 记完就别让 App 直接闪退
  };
}

/// [installGlobalCapture] 是否已经装过（防重复套娃）。
bool _captureInstalled = false;

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'log_bus.dart';

/// 崩溃落盘：把崩溃前的现场写到手机本地，下次启动第一行就报出来。
///
/// 为什么需要它
/// ------------
/// 日志总线只在内存里转，App 一崩、被系统杀掉，现场就没了。而崩溃恰恰是
/// 最需要看现场的时候。这里做三件事：
///
/// 1. **实时镜像**：每来一条日志就追加到 `last_run.log`，
///    所以哪怕进程被系统 `SIGKILL`（Android 杀后台就是这样），文件里也有东西；
/// 2. **崩溃快照**：捕获到未处理异常时，额外写一份 `last_crash.log`（带堆栈）；
/// 3. **下次启动自首**：启动时若发现上次"没正常退出"，就把那段日志灌回总线，
///    于是你连上电脑的第一屏就能看到上次的死因。
///
/// 为什么不用 adb logcat：要连电脑、要装 adb，崩溃后设备一重启就没了。
/// 写文件最土，但最靠得住。
class CrashStore {
  CrashStore._();

  static final CrashStore instance = CrashStore._();

  static const String _lastRun = 'last_run.log';
  static const String _lastCrash = 'last_crash.log';
  static const String _cleanExit = 'clean_exit.flag';

  /// 一次运行最多镜像多少行，防止跑一整天把文件写爆
  static const int _maxLines = 20000;

  Directory? _dir;
  IOSink? _sink;
  StreamSubscription<LogEntry>? _sub;
  bool _installed = false;
  int _written = 0;

  Future<void> install() async {
    if (_installed) return;
    _installed = true;

    try {
      _dir = await getApplicationSupportDirectory();
    } catch (e) {
      debugPrint('[CrashStore] 拿不到应用目录，崩溃落盘不可用：$e');
      return;
    }

    try {
      await _reportPreviousRun();
      await _startMirror();
    } catch (e) {
      debugPrint('[CrashStore] 初始化失败：$e');
    }
  }

  /// 上次是不是"没正常退出"？是就把现场捞回来。
  Future<void> _reportPreviousRun() async {
    final Directory dir = _dir!;
    final File clean = File('${dir.path}/$_cleanExit');
    final File crash = File('${dir.path}/$_lastCrash');
    final File lastRun = File('${dir.path}/$_lastRun');

    bool wasClean = false;
    try {
      wasClean = await clean.exists();
      if (wasClean) await clean.delete();
    } catch (_) {}

    // 崩溃快照最值钱，先报它
    try {
      if (await crash.exists()) {
        final String body = await crash.readAsString();
        if (body.trim().isNotEmpty) {
          L.e('CRASH', '════ 上次运行崩溃了，以下是当时的现场 ════');
          for (final String line in body.split('\n')) {
            if (line.trim().isNotEmpty) L.e('CRASH', line);
          }
          L.e('CRASH', '════ 现场结束（完整日志见手机日志页） ════');
        }
        await crash.delete();
      }
    } catch (_) {}

    // 异常退出 → 补最后 120 行
    try {
      if (!wasClean && await lastRun.exists()) {
        final List<String> lines = await lastRun.readAsLines();
        if (lines.isNotEmpty) {
          final int from = lines.length > 120 ? lines.length - 120 : 0;
          L.w(
            'CRASH',
            '上次运行没有正常退出（崩溃 / 被系统杀）。最后 ${lines.length - from} 行：',
          );
          for (int i = from; i < lines.length; i++) {
            final String line = lines[i].trim();
            if (line.isNotEmpty) L.w('PREV', line);
          }
          L.w('CRASH', '════ 上次现场结束 ════');
        }
        await lastRun.delete();
      }
    } catch (_) {}
  }

  Future<void> _startMirror() async {
    final File f = File('${_dir!.path}/$_lastRun');
    try {
      if (await f.exists()) await f.delete();
      _sink = f.openWrite(mode: FileMode.writeOnly);
    } catch (_) {
      _sink = null;
      return;
    }

    _sub = LogBus.instance.stream.listen((LogEntry e) {
      final IOSink? s = _sink;
      if (s == null || _written > _maxLines) return;
      try {
        s.writeln(e.toLine());
        _written++;
      } catch (_) {}
    });

    _installCrashHook();
  }

  void _installCrashHook() {
    final FlutterExceptionHandler? oldOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      _writeCrash('Flutter 框架异常',
          '${details.exceptionAsString()}\n${details.stack ?? StackTrace.empty}');
      oldOnError?.call(details);
    };

    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      _writeCrash('未捕获的异步异常', '$error\n$stack');
      return false; // 交回默认处理，runZonedGuarded 还会兜一层
    };
  }

  Future<void> _writeCrash(String kind, String detail) async {
    final Directory? dir = _dir;
    if (dir == null) return;
    try {
      final String time = DateTime.now().toString().split('.').first;
      final File f = File('${dir.path}/$_lastCrash');
      await f.writeAsString(
        '# 崩溃时间 $time\n# 类型 $kind\n$detail\n',
        mode: FileMode.write,
      );
    } catch (_) {}
  }

  /// 标记"这次是正常退出的"，下次启动就不会误报崩溃。
  Future<void> markCleanExit() async {
    final Directory? dir = _dir;
    if (dir == null) return;
    try {
      await File('${dir.path}/$_cleanExit')
          .writeAsString(DateTime.now().toString(), mode: FileMode.write);
      await _sink?.flush();
      await _sink?.close();
      _sink = null;
      // 顺手把日志订阅也断掉：不 cancel 会一直挂在 LogBus 上，
      // 而且 `_sub` 只赋值不读会被 analyzer 判成 unused_field。
      await _sub?.cancel();
      _sub = null;
    } catch (_) {}
  }

  /// 本地日志目录（调试页可以显示出来，方便找）
  String? get location => _dir?.path;
}

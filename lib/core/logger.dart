import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../common/debug/log_bus.dart';

/// 业务层日志门面（历史 API，保留兼容）。
///
/// **所有输出都会转到统一调试模块（[L] → LogBus → LogServer）**，
/// 所以手机上「调试 → 打开日志」看得到，电脑端 `tools/logview.py`
/// 也看得到，两处内容一致，不会再出现「一边有一边没有」。
///
/// 新代码建议直接用 `L.i('TAG', '消息')`，带 tag 更好筛；
/// 老代码的 `AppLogger.instance.info(...)` 不用改，行为已经一致。
class AppLogger extends ChangeNotifier {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  final List<String> _lines = [];
  String? _lastCommand;
  String? get lastCommand => _lastCommand;
  List<String> get lines => List.unmodifiable(_lines);

  void info(String message) {
    final now = DateTime.now();
    final stamp = '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    _lines.add('[$stamp] $message');
    if (_lines.length > 500) _lines.removeAt(0);
    // 统一走调试模块：缓冲 + 控制台 + TCP（电脑端）
    L.i('APP', message);
    notifyListeners();
  }

  void error(String message) {
    final now = DateTime.now();
    final stamp = '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    _lines.add('[$stamp] ❌ $message');
    if (_lines.length > 500) _lines.removeAt(0);
    L.e('APP', message);
    notifyListeners();
  }

  void command(String command) {
    _lastCommand = command;
    info('下发指令：$command');
  }

  void clear() {
    _lines.clear();
    notifyListeners();
  }

  String exportText() => _lines.join('\n');
}

String prettyJson(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value);

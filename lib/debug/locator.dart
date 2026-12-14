import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'log_bus.dart';

/// 长按定位的输出详细程度。
enum LocateVerbosity {
  /// 精简：一行，给你自己看的（"我点了哪个按钮"）。
  simple,

  /// 详细：整条控件链 + 尺寸 + 源码位置，给 AI 用来定位源码。
  detail,
}

/// 长按定位：**不用改任何界面代码**，按住屏幕就能把控件"名字"打到日志里。
///
/// - 按住 **3 秒** → 把这块控件上的文字复制到剪贴板（系统复制）
/// - 按住 **5 秒** → 把控件信息打成日志，并复制到剪贴板
///
/// 5 秒那次输出什么，由 [verbosity] 决定：
/// - 精简：`点击 TextButton「开始校准」`（一行，你自己看）
/// - 详细：控件类型 / 文字 / 尺寸 / 父级链 / 源码位置（粘给 AI 定位）
///
/// 原理：Flutter 的每个 RenderObject 记着"我是哪个 Element 创建的"
/// （[RenderObject.debugCreator]），Element 又知道父级链。在按下的坐标做一次
/// 命中测试就能反查出整条控件链。这也是官方 Inspector 的做法，只是做成了
/// "长按触发"，不需要连电脑、不需要开 DevTools。
class WidgetLocator {
  WidgetLocator._();

  static final WidgetLocator instance = WidgetLocator._();

  static const Duration copyAfter = Duration(seconds: 3);
  static const Duration locateAfter = Duration(seconds: 5);
  static const double _moveSlop = 24;

  static const String _prefKey = 'locate_verbosity';
  static const String _prefKeyOn = 'locate_enabled';

  bool enabled = true;

  /// 当前输出模式，默认精简（给自己看）；AI 排查时切详细。
  LocateVerbosity verbosity = LocateVerbosity.simple;

  bool _installed = false;

  final Map<int, _Hold> _holds = <int, _Hold>{};

  /// 最近一次定位结果（调试页可以看、也可以再复制一次）。
  String? lastReport;

  /// 启动时读回上次的选择，别每次都手动设。
  Future<void> loadPrefs() async {
    try {
      final SharedPreferences p = await SharedPreferences.getInstance();
      enabled = p.getBool(_prefKeyOn) ?? true;
      verbosity = (p.getString(_prefKey) == 'detail')
          ? LocateVerbosity.detail
          : LocateVerbosity.simple;
    } catch (_) {
      // 读不到就用默认值，不影响使用
    }
  }

  Future<void> setVerbosity(LocateVerbosity v) async {
    verbosity = v;
    try {
      final SharedPreferences p = await SharedPreferences.getInstance();
      await p.setString(
          _prefKey, v == LocateVerbosity.detail ? 'detail' : 'simple');
    } catch (_) {}
    L.i('LOC', '长按定位输出切到「${_verbosityName(v)}」');
  }

  Future<void> setEnabled(bool on) async {
    enabled = on;
    try {
      final SharedPreferences p = await SharedPreferences.getInstance();
      await p.setBool(_prefKeyOn, on);
    } catch (_) {}
    L.i('LOC', on ? '长按定位已开启' : '长按定位已关闭');
  }

  String _verbosityName(LocateVerbosity v) =>
      v == LocateVerbosity.detail ? '详细（给 AI）' : '精简（自己看）';

  void install() {
    if (_installed) return;
    _installed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    L.i(
      'LOC',
      '长按定位已启用：按住 3 秒复制文字，5 秒输出定位（当前：${_verbosityName(verbosity)}）',
    );
  }

  /// 手动定位一次（调试页的按钮用）。
  Future<String> locateAt(Offset position) async {
    final Element? el = _elementAt(position);
    final String report = verbosity == LocateVerbosity.detail
        ? _buildDetail(el, position)
        : _buildSimple(el, position);
    lastReport = report;
    await _copy(report);
    L.i('LOC', report);
    return report;
  }

  // ───────────────────────── 指针跟踪 ─────────────────────────

  void _onPointer(PointerEvent e) {
    if (!enabled) return;

    if (e is PointerDownEvent) {
      _cancel(e.pointer);
      final _Hold h = _Hold(e.position);
      h.timer3 = Timer(copyAfter, () => _doCopy(h));
      h.timer5 = Timer(locateAfter, () => _doLocate(h));
      _holds[e.pointer] = h;
      return;
    }

    if (e is PointerMoveEvent) {
      final _Hold? h = _holds[e.pointer];
      if (h != null && (e.position - h.start).distance > _moveSlop) {
        _cancel(e.pointer);
      }
      return;
    }

    if (e is PointerUpEvent || e is PointerCancelEvent) {
      _cancel(e.pointer);
    }
  }

  void _cancel(int pointer) {
    final _Hold? h = _holds.remove(pointer);
    if (h == null) return;
    h.timer3?.cancel();
    h.timer5?.cancel();
  }

  Future<void> _doCopy(_Hold h) async {
    final Element? el = _elementAt(h.start);
    final String? text = el == null ? null : _textOf(el);
    if (text == null || text.isEmpty) {
      L.d('LOC', '长按 3 秒：这个位置没有可复制的文字');
      return;
    }
    await _copy(text);
    HapticFeedback.selectionClick();
    L.i('LOC', '已复制文字：「${_clip(text, 60)}」');
  }

  Future<void> _doLocate(_Hold h) async {
    await locateAt(h.start);
    HapticFeedback.heavyImpact();
    if (verbosity == LocateVerbosity.detail) {
      L.i('LOC', '详细版已复制到剪贴板，直接粘给 AI 用');
    } else {
      L.i('LOC', '精简版已输出（要给 AI 看详细版：调试 - 长按定位 - 详细）');
    }
  }

  // ───────────────────────── 反查控件 ─────────────────────────

  int get _viewId =>
      WidgetsBinding.instance.platformDispatcher.implicitView?.viewId ?? 0;

  Element? _elementAt(Offset position) {
    try {
      final HitTestResult result = HitTestResult();
      WidgetsBinding.instance.hitTestInView(result, position, _viewId);

      // 快路：带符号的包（debug / LOG_IN_RELEASE）里，RenderObject 记着创建者
      for (final HitTestEntry entry in result.path) {
        final HitTestTarget target = entry.target;
        if (target is RenderObject) {
          final Object? creator = target.debugCreator;
          if (creator is DebugCreator) {
            return creator.element;
          }
        }
      }

      // 慢路：符号被剥掉的包，按 renderObject 反查元素树。
      // 只在长按 5 秒时走一次（几千个节点，几十毫秒），不影响正常使用。
      for (final HitTestEntry entry in result.path) {
        final HitTestTarget target = entry.target;
        if (target is RenderObject) {
          final Element? found = _findByRenderObject(target);
          if (found != null) return found;
        }
      }
    } catch (e, s) {
      L.e('LOC', '命中测试失败：$e', null, s);
    }
    return null;
  }

  Element? _findByRenderObject(RenderObject target) {
    Element? found;
    void visit(Element e) {
      if (found != null) return;
      if (identical(e.renderObject, target)) {
        found = e;
        return;
      }
      e.visitChildElements(visit);
    }

    final Element? root = WidgetsBinding.instance.rootElement;
    if (root == null) return null;
    visit(root);
    return found;
  }

  // ───────────────────────── 两种输出 ─────────────────────────

  /// 精简版：一行，你自己看得懂"我按的是哪个东西"。
  String _buildSimple(Element? el, Offset pos) {
    if (el == null) {
      return '点击 (${pos.dx.round()}, ${pos.dy.round()}): 空白区域，没有控件';
    }
    final String type = _shortType(el);
    final String? text = _textOf(el);
    if (text == null || text.isEmpty) {
      return '点击 $type (${pos.dx.round()}, ${pos.dy.round()})';
    }
    return '点击 $type「${_clip(text, 30)}」';
  }

  /// 详细版：给 AI 定位源码用。
  String _buildDetail(Element? el, Offset pos) {
    final StringBuffer b = StringBuffer();
    b.writeln('════════ 长按定位（详细）════════');
    b.writeln('时间: ${_now()}');
    b.writeln('坐标: (${pos.dx.round()}, ${pos.dy.round()})');

    if (el == null) {
      b.writeln('控件: 这里没有可识别控件（空白区域 / 被遮挡）');
      return b.toString();
    }

    final String? text = _textOf(el);
    final Widget w = el.widget;

    String sizeText = '?';
    String originText = '?';
    final RenderObject? ro = el.renderObject;
    if (ro is RenderBox && ro.hasSize) {
      final Size s = ro.size;
      final Offset o = ro.localToGlobal(Offset.zero);
      sizeText = '${s.width.toStringAsFixed(1)}×${s.height.toStringAsFixed(1)}';
      originText = '(${o.dx.round()}, ${o.dy.round()})';
    }

    b.writeln('控件: ${w.runtimeType}');
    if (text != null && text.isNotEmpty) {
      b.writeln('文字: 「${_clip(text, 80)}」');
    }
    final Key? key = w.key;
    if (key != null) b.writeln('Key : ${_keyText(key)}');
    b.writeln('尺寸: $sizeText   左上角: $originText');

    final String? sem = _semantics(el);
    if (sem != null && sem.isNotEmpty) b.writeln('语义: $sem');

    b.writeln('链条: ${_chain(el, 10)}');

    final String? loc = _creationLocation(el);
    if (loc != null && loc.isNotEmpty) b.writeln('源码: $loc');

    if (text != null && text.isNotEmpty) {
      b.writeln('搜法: 在 lib/ 里搜「${_clip(text, 30)}」即可定位到源码');
    }
    b.writeln('（这段已经复制到剪贴板，直接粘给 AI）');
    return b.toString();
  }

  /// 控件类型名去掉泛型噪音：`TextButton` 而不是 `TextButton<Widget>`。
  String _shortType(Element el) {
    final String s = el.widget.runtimeType.toString();
    final int i = s.indexOf('<');
    return i > 0 ? s.substring(0, i) : s;
  }

  String _chain(Element el, int max) {
    final List<String> parts = <String>[];
    Element? cur = el;
    int i = 0;
    while (cur != null && i < max) {
      parts.add(_short(cur));
      Element? parent;
      cur.visitAncestorElements((Element a) {
        parent = a;
        return false;
      });
      cur = parent;
      i++;
    }
    return parts.isEmpty ? '?' : parts.join(' ← ');
  }

  String _short(Element e) {
    final Widget w = e.widget;
    final StringBuffer b = StringBuffer(_shortType(e));
    final Key? k = w.key;
    if (k != null) b.write('[${_keyText(k)}]');
    final String? t = _textOfWidget(w);
    if (t != null && t.trim().isNotEmpty) b.write('「${_clip(t, 24)}」');
    return b.toString();
  }

  String? _textOfWidget(Widget w) {
    if (w is Text) return w.data ?? w.textSpan?.toPlainText();
    if (w is RichText) return w.text.toPlainText();
    if (w is EditableText) return w.controller.text;
    if (w is Tooltip) return w.message;
    if (w is Icon) {
      final int? cp = w.icon?.codePoint;
      return cp == null ? null : 'icon:${cp.toRadixString(16)}';
    }
    return null;
  }

  String? _textOf(Element el) {
    final String? own = _textOfWidget(el.widget);
    if (own != null && own.trim().isNotEmpty) return own.trim();

    String? found;
    int visited = 0;

    void visit(Element e) {
      if (found != null || visited > 300) return;
      visited++;
      final String? t = _textOfWidget(e.widget);
      if (t != null && t.trim().isNotEmpty) {
        found = t.trim();
        return;
      }
      e.visitChildElements(visit);
    }

    el.visitChildElements(visit);
    return found;
  }

  String? _semantics(Element el) {
    try {
      final SemanticsNode? node = el.renderObject?.debugSemantics;
      if (node == null) return null;
      final String label = node.label ?? '';
      final String hint = node.hint ?? '';
      final StringBuffer b = StringBuffer();
      if (label.isNotEmpty) b.write(label);
      if (hint.isNotEmpty) {
        if (b.isNotEmpty) b.write(' / ');
        b.write(hint);
      }
      return b.toString();
    } catch (_) {
      return null;
    }
  }

  String? _creationLocation(Element el) {
    try {
      final Object? creator = el.renderObject?.debugCreator;
      if (creator == null) return null;
      final String s = creator.toString();
      final RegExp re =
          RegExp(r'(file:[^\s]+|package:[^\s]+|lib[/\\][^\s]+):(\d+)');
      final RegExpMatch? m = re.firstMatch(s);
      if (m != null) {
        final String path = m.group(1)!.split('/').last;
        return '$path:${m.group(2)}';
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  String _keyText(Key k) {
    if (k is ValueKey) return '${k.value}';
    return k.toString();
  }

  String _clip(String s, int max) {
    final String one = s.replaceAll('\n', ' ⏎ ').trim();
    return one.length <= max ? one : '${one.substring(0, max)}…';
  }

  String _now() {
    final DateTime t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.'
        '${t.millisecond.toString().padLeft(3, '0')}';
  }

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (e) {
      L.w('LOC', '复制失败：$e');
    }
  }
}

class _Hold {
  _Hold(this.start);

  final Offset start;
  Timer? timer3;
  Timer? timer5;
}

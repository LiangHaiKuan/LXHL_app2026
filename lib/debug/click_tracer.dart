import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'log_bus.dart';

/// 「每点一下就打一条日志」。
///
/// 你说的那种感觉 —— 点一个按钮就冒一行出来告诉你走到哪一步了 —— 就是它。
/// 它挂在全局指针路由上，**不改任何界面代码**，新写的页面自动就有。
///
/// 输出长这样：
///
/// ```
/// 15:26:31.208 T/CLICK 点击 「开始校准」 (FilledButton)  @ (168,452)
/// 15:26:33.914 T/CLICK 点击 「停止」 (FilledButton)  @ (168,452)
/// ```
///
/// 为什么不用 `debugPrint` 手动打桩：手打桩要改代码、要记得删、改一处漏三处。
/// 全局拦截的好处是「一次接好，全 App 都有」，而且不会漏。
///
/// 为什么不像心跳那样每秒刷：点击是按需触发的，刷屏反而把现场的时序冲掉。
class ClickTracer {
  ClickTracer._();

  static final ClickTracer instance = ClickTracer._();

  /// 默认关闭：不想一上来就被点击日志刷屏。
  /// 需要时到「调试」页把「点击日志」开关打开即可，钩子一直装着，打开就生效。
  bool enabled = false;

  bool _installed = false;

  /// 长按已经被定位模块接管时，别再重复打点击（否则 3 秒/5 秒那次会多一行噪音）。
  static const int _longPressMs = 1200;

  Offset? _downAt;
  int _downMs = 0;

  void install() {
    if (_installed) return;
    _installed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    L.i('CLICK', enabled
        ? '点击追踪已就绪并启用：每点一下都会打一行 T/CLICK'
        : '点击追踪已就绪（默认关闭，调试页开关可打开）');
  }

  void _onPointer(PointerEvent e) {
    if (!enabled) return;

    if (e is PointerDownEvent) {
      _downAt = e.position;
      _downMs = DateTime.now().millisecondsSinceEpoch;
      return;
    }

    if (e is PointerUpEvent) {
      final Offset? start = _downAt;
      _downAt = null;
      if (start == null) return;

      // 长按（会触发定位/复制）就不重复打点击日志了
      final int held = DateTime.now().millisecondsSinceEpoch - _downMs;
      if (held >= _longPressMs) return;

      // 滑动手势也不算点击
      if ((e.position - start).distance > 24) return;

      _report(e.position);
      return;
    }

    if (e is PointerCancelEvent) {
      _downAt = null;
    }
  }

  void _report(Offset pos) {
    try {
      final WidgetsBinding binding = WidgetsBinding.instance;
      final int viewId =
          binding.platformDispatcher.implicitView?.viewId ?? 0;

      final HitTestResult result = HitTestResult();
      binding.hitTestInView(result, pos, viewId);

      final String? label = _labelOf(result);
      if (label == null) {
        L.d('CLICK', '点击空白 (${pos.dx.round()}, ${pos.dy.round()})');
        return;
      }

      final String text = label.isEmpty
          ? '点击 (${pos.dx.round()}, ${pos.dy.round()})'
          : '点击 $label  @ (${pos.dx.round()}, ${pos.dy.round()})';
      L.i('CLICK', text);
    } catch (_) {
      // 追踪本身出问题不能影响 App 正常运行
    }
  }

  /// 从命中结果里挑出最有信息量的那个控件，拼成 `「文字」(类型)`。
  String? _labelOf(HitTestResult result) {
    String? bestText;
    String? bestType;
    String? anyType;

    for (final HitTestEntry entry in result.path) {
      final HitTestTarget target = entry.target;
      if (target is! RenderObject) continue;

      final Element? el = _elementOf(target);
      if (el == null) continue;

      final String type = _shortType(el);
      anyType ??= type;

      final String? t = _textOf(el);
      if (t != null && t.isNotEmpty) {
        bestText = t;
        bestType = type;
        break; // 从最上层开始找，第一个带文字的就是"用户看到的东西"
      }
    }

    if (bestText != null) {
      final String one = bestText.replaceAll('\n', ' ').trim();
      final String shown = one.length <= 24 ? one : '${one.substring(0, 24)}…';
      return '「$shown」($bestType)';
    }
    if (anyType != null) return '($anyType)';
    return null;
  }

  Element? _elementOf(RenderObject ro) {
    final Object? creator = ro.debugCreator;
    if (creator is DebugCreator) return creator.element;

    // 符号被剥掉时退化成按 renderObject 反查（只在用户点击时走一次）
    Element? found;
    void visit(Element e) {
      if (found != null) return;
      if (identical(e.renderObject, ro)) {
        found = e;
        return;
      }
      e.visitChildElements(visit);
    }

    final Element? root = WidgetsBinding.instance.rootElement;
    if (root != null) visit(root);
    return found;
  }

  String _shortType(Element el) {
    final String s = el.widget.runtimeType.toString();
    final int i = s.indexOf('<');
    return i > 0 ? s.substring(0, i) : s;
  }

  String? _textOf(Element el) {
    String? found;
    int visited = 0;

    void visit(Element e) {
      if (found != null || visited > 120) return;
      visited++;
      final String? t = _textOfWidget(e.widget);
      if (t != null && t.trim().isNotEmpty) {
        found = t.trim();
        return;
      }
      e.visitChildElements(visit);
    }

    final String? own = _textOfWidget(el.widget);
    if (own != null && own.trim().isNotEmpty) return own.trim();
    el.visitChildElements(visit);
    return found;
  }

  String? _textOfWidget(Widget w) {
    if (w is Text) return w.data ?? w.textSpan?.toPlainText();
    if (w is RichText) return w.text.toPlainText();
    if (w is Tooltip) return w.message;
    if (w is Icon) return null; // 图标本身没有语义价值，交给上层文字
    return null;
  }
}

import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 扫码反馈（模块内部）：声音 + 震动。
///
/// 历史问题：旧实现只有 `HapticFeedback.mediumImpact()`，**没有任何声音**，
/// 而震动强度依赖手机马达，部分机型几乎感觉不到 → 现场看起来「扫完没反应」。
/// 现在改成：
///   · 声音：播放打包好的 wav（assets/sounds/beep.wav），不依赖马达；
///   · 震动：HapticFeedback（不支持/被系统关掉时静默失败，不影响流程）；
///   · 重复码：低沉告警音 + **持续震动**，直到换一个码 / 离开页面才停。
///
/// 声音与震动都可以在「扫码配置 → 提示反馈」里单独关掉。
class ScanFeedback {
  ScanFeedback._();

  static bool soundEnabled = true;
  static bool vibrateEnabled = true;

  static void configure({
    required bool sound,
    required bool vibrate,
  }) {
    soundEnabled = sound;
    vibrateEnabled = vibrate;
    if (!sound) {
      unawaited(_stopAll());
    }
  }

  // ---- 播放器（复用实例，避免每次 new 造成 1~2 秒延迟）----
  static AudioPlayer? _beep;
  static AudioPlayer? _dup;
  static bool _ready = false;

  static Future<void> _init() async {
    if (_ready) return;
    _ready = true;
    try {
      _beep = AudioPlayer();
      _dup = AudioPlayer();
      for (final p in [_beep, _dup]) {
        await p?.setReleaseMode(ReleaseMode.stop);
      }
    } catch (e) {
      debugPrint('[扫码模块] 初始化提示音失败（不阻断扫码）：$e');
    }
  }

  /// 预热：进入扫码页时调一次，第一次「嘟」不会有延迟。
  static Future<void> warmUp() async {
    await _init();
    try {
      await _beep?.setSource(AssetSource('sounds/beep.wav'));
      await _dup?.setSource(AssetSource('sounds/dup.wav'));
    } catch (e) {
      debugPrint('[扫码模块] 预载提示音失败（改按需播放）：$e');
    }
  }

  static Future<void> _play(AudioPlayer? p, String asset) async {
    if (!soundEnabled) return;
    await _init();
    try {
      final player = p ?? (asset.contains('dup') ? _dup : _beep);
      if (player == null) return;
      await player.stop();
      await player.play(AssetSource(asset), volume: 1.0);
    } catch (e) {
      // 音频通道失败（静音模式 / 被占用 / 机型限制）→ 退回系统按键音，
      // 至少让人知道「扫到了」。
      debugPrint('[扫码模块] 提示音播放失败，改用系统音：$e');
      try {
        await SystemSound.play(SystemSoundType.click);
      } catch (_) {}
    }
  }

  static Future<void> _stopAll() async {
    try {
      await _beep?.stop();
    } catch (_) {}
    try {
      await _dup?.stop();
    } catch (_) {}
  }

  // ---- 重复码「一直震」----
  static Timer? _dupTimer;
  static DateTime _dupLastSeen = DateTime.fromMillisecondsSinceEpoch(0);

  /// 扫到新码：嘟一声 + 短震。
  static void success() {
    stopDuplicate();
    if (soundEnabled) unawaited(_play(_beep, 'sounds/beep.wav'));
    if (vibrateEnabled) {
      try {
        HapticFeedback.mediumImpact();
      } catch (_) {}
    }
  }

  /// 扫到重复码：低沉告警 + 持续震动（每 500ms 一轮，直到不再扫到这个码）。
  static void duplicate() {
    _dupLastSeen = DateTime.now();
    if (_dupTimer != null) return;
    if (soundEnabled) unawaited(_play(_dup, 'sounds/dup.wav'));
    if (vibrateEnabled) _pulse();
    _dupTimer = Timer.periodic(const Duration(milliseconds: 500), (t) {
      // 1.5 秒内没有再扫到同一个码 → 认为码已移开，停。
      if (DateTime.now().difference(_dupLastSeen) >
          const Duration(milliseconds: 1500)) {
        stopDuplicate();
        return;
      }
      if (soundEnabled) unawaited(_play(_dup, 'sounds/dup.wav'));
      if (vibrateEnabled) _pulse();
    });
  }

  static void _pulse() {
    try {
      HapticFeedback.heavyImpact();
    } catch (_) {}
  }

  static void stopDuplicate() {
    _dupTimer?.cancel();
    _dupTimer = null;
  }

  /// 被过滤 / 超个数上限等「不算成功也不算重复」的提示：一声 + 两下重震。
  static void error() {
    if (soundEnabled) unawaited(_play(_dup, 'sounds/dup.wav'));
    if (vibrateEnabled) {
      _pulse();
      Timer(const Duration(milliseconds: 140), _pulse);
    }
  }

  /// 单纯震动（不带声音），给「点确定但还没扫到」这类界面提示用。
  static void vibrate() {
    if (!vibrateEnabled) return;
    try {
      HapticFeedback.mediumImpact();
    } catch (_) {}
  }

  /// 页面退出时调用，确保不会留着震动。
  static void dispose() {
    stopDuplicate();
    unawaited(_stopAll());
  }
}

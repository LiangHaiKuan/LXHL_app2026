import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../common/common_services.dart';

/// 本机设备信息（CSV 第一行 `#meta` 的 `device` / `phone_model` 用）。
class LocalDeviceInfo {
  const LocalDeviceInfo({required this.deviceId, required this.phoneModel});

  /// device_id：手机型号 ASCII 清洗值（与云盘设备目录一致）。
  final String deviceId;

  /// 手机原始型号（`Build.MODEL`，不清洗）。
  final String phoneModel;
}

/// 设备标识：取 Android `Build.MODEL` → ASCII 清洗 → 本地持久化固定。
///
/// 规则见架构文档 §3.3：字母数字保留、去空格/括号/特殊符号、`-` 只留中间；
/// 同型号第二台需装机时手动加 `-2`（当前现场无同型号，默认直接型号）；
/// 清数据/重装会按型号重新生成（型号没变 → 还是同名）。
class DeviceIdentity {
  const DeviceIdentity._();

  static const MethodChannel _channel = MethodChannel('c3_4g/native_audio');
  static const String _prefsKey = 'common_device_id_v1';

  static LocalDeviceInfo? _cached;

  static Future<LocalDeviceInfo> load() async {
    final cached = _cached;
    if (cached != null) return cached;

    String model = '';
    try {
      final info = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getDeviceInfo',
      );
      model = (info?['model'] ?? '').toString().trim();
    } catch (_) {
      // 原生通道不可用（旧安装包/测试环境）时走兜底型号。
      model = '';
    }
    if (model.isEmpty) model = 'Android';

    final configDeviceId = CommonServices.instance.config.deviceId.trim();
    String deviceId;
    if (configDeviceId.isNotEmpty) {
      deviceId = sanitizeDeviceId(configDeviceId);
    } else {
      try {
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString(_prefsKey)?.trim() ?? '';
        if (saved.isNotEmpty) {
          deviceId = saved;
        } else {
          deviceId = sanitizeDeviceId(model);
          await prefs.setString(_prefsKey, deviceId);
        }
      } catch (_) {
        deviceId = sanitizeDeviceId(model);
      }
    }

    final result = LocalDeviceInfo(deviceId: deviceId, phoneModel: model);
    _cached = result;
    return result;
  }

  /// 型号清洗成合法 ASCII device_id：`^[A-Za-z0-9][A-Za-z0-9_-]*$`。
  static String sanitizeDeviceId(String raw) {
    final buffer = StringBuffer();
    for (final rune in raw.runes) {
      final isDigit = rune >= 0x30 && rune <= 0x39;
      final isUpper = rune >= 0x41 && rune <= 0x5A;
      final isLower = rune >= 0x61 && rune <= 0x7A;
      final isDash = rune == 0x2D;
      if (isDigit || isUpper || isLower || isDash) {
        buffer.writeCharCode(rune);
      }
    }
    var id = buffer.toString().replaceAll(RegExp(r'-+'), '-');
    id = id.replaceAll(RegExp(r'^-+|-+$'), '');
    if (id.isEmpty || !RegExp(r'^[A-Za-z0-9]').hasMatch(id)) {
      if (id.isNotEmpty) {
        id = 'D$id';
      } else {
        // 型号全中文/全符号：用原始型号的确定性哈希兜底，保证每次一致。
        var hash = 0x811C9DC5;
        for (final unit in raw.codeUnits) {
          hash ^= unit;
          hash = (hash * 0x01000193) & 0xFFFFFFFF;
        }
        final hex = hash.toRadixString(16).padLeft(8, '0').substring(0, 6);
        id = 'Android-$hex';
      }
    }
    return id;
  }
}

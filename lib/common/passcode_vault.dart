import 'package:shared_preferences/shared_preferences.dart';

/// 密码通过后的 30 天免输缓存（通用库各密码入口共用）。
///
/// 各密码入口用 [scope] 区分（如 `anomaly_stats` / `beta` / `config_sync`）：
/// - 密码验证通过后调 [remember] 记住密码与通过时间；
/// - 30 天内再次进入时 [recall] 返回记住的密码，调用方直接放行，不再弹密码框；
/// - 超过 30 天、卸载重装、或密码已变更（与 [expected] 不一致）时自动失效，
///   需重新输入一次密码。
class PasscodeVault {
  PasscodeVault._();

  /// 记住时长：30 天。
  static const Duration rememberDuration = Duration(days: 30);

  static const String _prefix = 'common_passcode_v1_';

  static String _key(String scope) => '$_prefix$scope';

  /// 密码验证通过后调用：记住该密码，30 天内免输。
  static Future<void> remember(String scope, String password) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    await prefs.setString(_key(scope), '$now\n$password');
  }

  /// 取回 30 天内记住的密码；没有/已过期/与 [expected] 不一致时返回 null。
  static Future<String?> recall(String scope, {required String expected}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(scope));
    if (raw == null) return null;
    final idx = raw.indexOf('\n');
    if (idx <= 0) {
      await prefs.remove(_key(scope));
      return null;
    }
    final recordedAt = int.tryParse(raw.substring(0, idx));
    final password = raw.substring(idx + 1);
    final expired = recordedAt == null ||
        DateTime.now().millisecondsSinceEpoch - recordedAt >=
            rememberDuration.inMilliseconds;
    if (expired || password != expected) {
      await prefs.remove(_key(scope));
      return null;
    }
    return password;
  }

  /// 清除某入口的免输记忆（如用户主动锁定内测模式）。
  static Future<void> forget(String scope) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(scope));
  }
}

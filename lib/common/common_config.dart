import '../core/app_info.dart';

/// 通用基础模块共享配置（软件更新 / 问题反馈 / 工厂异常统计表 /
/// CSV 表格自动上传 / 通用配置上传下载 / 坚果云 WebDAV）。
///
/// 所有通用模块统一收口在 `lib/common/` 下，业务代码不直接拼坚果云路径、
/// 不直接发 HTTP 请求。
///
/// 凭证按需求直接写死在代码里（不打算改）：坚果云注册邮箱 + 第三方应用密码。
/// 仍保留 `--dart-define` 覆盖口子（打包时传 `DAV_USERNAME` / `DAV_PASSWORD` 可覆盖）。
/// 注意：写死在 APK 里的凭证可以被反编译拿到（内部自用可接受，架构文档 §10.3）。
class CommonConfig {
  const CommonConfig({
    this.appCode = defaultAppCode,
    this.appName = kAppName,
    this.appVersion = kAppVersion,
    this.davBaseUrl = defaultDavBaseUrl,
    this.rootDir = defaultRootDir,
    this.username = davUsername,
    this.password = davPassword,
    this.betaPassword = betaPasswordEnv,
    this.configSyncPassword = configSyncPasswordEnv,
    this.jianguoWebCookie = jianguoWebCookieEnv,
    this.deviceId = defaultDeviceId,
  });

  /// 本 App 在坚果云总目录下的目录名；App 侧由 `lib/core/common_binding.dart`
  /// 的 `kCommonAppCode` 通过 `CommonServices.configure` 注入覆盖。
  static const String defaultAppCode =
      String.fromEnvironment('COMMON_APP_CODE', defaultValue: 'C3-4G');

  static const String defaultDavBaseUrl = String.fromEnvironment(
    'DAV_BASE_URL',
    defaultValue: 'https://dav.jianguoyun.com/dav/',
  );

  static const String defaultRootDir =
      String.fromEnvironment('DAV_ROOT_DIR', defaultValue: 'LXHL_app_data');

  /// 坚果云注册邮箱（Basic Auth 用户名）—— 写死。
  static const String davUsername =
      String.fromEnvironment('DAV_USERNAME', defaultValue: '1975005859@qq.com');

  /// 坚果云第三方应用密码（不是登录密码）—— 写死。
  static const String davPassword =
      String.fromEnvironment('DAV_PASSWORD', defaultValue: 'axvke363tjbzcgvk');

  /// 内测版本解锁密码（输入后可发现并下载其他系列 App）—— 写死 `lxhl`。
  static const String betaPasswordEnv =
      String.fromEnvironment('BETA_PASSWORD', defaultValue: 'lxhl');

  /// 通用配置上传密码（把手机本地配置推送到云端时需要输入）—— 默认 `lhk`。
  static const String configSyncPasswordEnv =
      String.fromEnvironment('CONFIG_SYNC_PASSWORD', defaultValue: 'lhk');

  /// 坚果云网页登录 Cookie（仅用于查询本月剩余流量，可选）。
  ///
  /// 网页接口 `d/ajax/userop/getUserInfo` 只认网页登录态、不认 WebDAV 应用密码；
  /// 目前留空 = 不查询（占位），打包时可通过 `--dart-define=JIANGUO_WEB_COOKIE=...`
  /// 注入整段 Cookie 启用真实流量查询。
  static const String jianguoWebCookieEnv =
      String.fromEnvironment('JIANGUO_WEB_COOKIE', defaultValue: '');

  /// 设备代号（手机型号 ASCII 清洗值），未配置时由上层自行生成/补充。
  static const String defaultDeviceId =
      String.fromEnvironment('DEVICE_ID', defaultValue: '');

  final String appCode;
  final String appName;
  final String appVersion;
  final String davBaseUrl;
  final String rootDir;
  final String username;
  final String password;
  final String betaPassword;
  final String configSyncPassword;
  final String jianguoWebCookie;
  final String deviceId;

  bool get hasDavCredentials => username.isNotEmpty && password.isNotEmpty;

  /// 把 [path]（相对总目录，`/` 分隔）拼成完整 WebDAV URI。
  ///
  /// 每一段单独做 UTF-8 百分号编码（中文 CSV 文件名必须编码，见架构文档 §5），
  /// 全 ASCII 段编码后不变、可重复调用。
  Uri davUri(String path) {
    final base = davBaseUrl.endsWith('/') ? davBaseUrl : '$davBaseUrl/';
    final segments = <String>[
      ...rootDir.split('/').where((s) => s.isNotEmpty),
      ...path.split('/').where((s) => s.isNotEmpty),
    ];
    return Uri.parse('$base${segments.map((s) => Uri.encodeComponent(s)).join('/')}');
  }

  CommonConfig copyWith({
    String? appCode,
    String? appName,
    String? appVersion,
    String? davBaseUrl,
    String? rootDir,
    String? username,
    String? password,
    String? betaPassword,
    String? configSyncPassword,
    String? jianguoWebCookie,
    String? deviceId,
  }) {
    return CommonConfig(
      appCode: appCode ?? this.appCode,
      appName: appName ?? this.appName,
      appVersion: appVersion ?? this.appVersion,
      davBaseUrl: davBaseUrl ?? this.davBaseUrl,
      rootDir: rootDir ?? this.rootDir,
      username: username ?? this.username,
      password: password ?? this.password,
      betaPassword: betaPassword ?? this.betaPassword,
      configSyncPassword: configSyncPassword ?? this.configSyncPassword,
      jianguoWebCookie: jianguoWebCookie ?? this.jianguoWebCookie,
      deviceId: deviceId ?? this.deviceId,
    );
  }
}

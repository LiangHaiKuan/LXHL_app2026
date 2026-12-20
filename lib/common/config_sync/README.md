# 通用配置上传/下载库（`lib/common/config_sync/`）

职责：**只负责**云端通用配置文档 `{app}/config/default.json` 的原样下载/上传与本地保存；
**不解析 JSON**（各 App 的 JSON 字段含义/生效方式不同，由 App 层读取原文后自行解析）。

## 接口（`ConfigSyncService`）

```dart
abstract class ConfigSyncService {
  /// 云端配置相对路径，例如 `C3-4G/config/default.json`
  String get cloudConfigPath;

  /// GET 云端配置原文（去掉 UTF-8 BOM，不解析 JSON）
  Future<String> fetchCloudConfigText();

  /// PUT 覆盖云端配置原文；password 必须等于 CommonConfig.configSyncPassword
  /// （默认 lhk，可 --dart-define=CONFIG_SYNC_PASSWORD 覆盖）
  Future<void> pushLocalConfigText(String text, {required String password});

  /// 读取本地保存的配置原文；不存在返回 null
  Future<String?> loadLocalConfigText();

  /// 保存配置原文到本地（供 App 层自行解析/生效）
  Future<void> saveLocalConfigText(String text);

  /// 本地配置原文文件路径：{App 文档目录}/common/config_sync/default.json
  Future<String> localConfigPath();
}
```

调用入口：`CommonServices.instance.configSync`。

## 规则

- 云端路径：`{app}/config/default.json`（共用云盘约定，各 App 各自一份）
- 下载：GET 云端原文 → 页面保存到本地文件；App 层可调 `loadLocalConfigText()` 拿原文再解析，按云端参数恢复本地配置
- 上传：本地配置原文 PUT 全量覆盖云端；必须输入密码（默认 `lhk`），密码错误直接拒绝且不会发请求
- 不做 JSON 校验/合并/解析；不做自动轮询

## 页面

`ConfigSyncPage(services: services)`（入口「更多 → 通用基础模块 → 通用配置上传/下载」）：

- 显示云端路径、本地文件路径；
- 「从云端下载配置」：拉取云端 `config/default.json` → 写入本地文件 → 填到文本框；
- 文本框显示/可编辑本地配置原文；「上传本地配置到云端」弹窗输入密码（默认 `lhk`），
  成功后同步保存到本地文件。

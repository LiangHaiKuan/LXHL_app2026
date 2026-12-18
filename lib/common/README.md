# 通用基础模块（`lib/common/`）

所有 App 都会用到的 3 个独立功能，统一收口在这里。接口与架构已搭好，具体页面交互下一轮逐个接入。

设计依据：`docs/手机App与坚果云盘通信架构设计.md`（v4.7，坚果云 WebDAV）。

## 目录结构

```
lib/common/
├── common.dart                     # 统一导出
├── common_services.dart            # 服务容器（DI 入口：CommonServices.instance）
├── config/
│   └── common_config.dart          # 编译参数、App 代号、WebDAV 根地址/凭证、路径编码
├── webdav/
│   ├── dav_models.dart             # DavEntry / DavException / CommonModuleException
│   ├── dav_client.dart             # DavClient 抽象接口
│   ├── dav_paths.dart              # 云端目录/文件名约定
│   └── http_dav_client.dart        # WebDAV 默认实现（Basic Auth / PROPFIND / GET / PUT / MKCOL）
├── update/
│   ├── update_models.dart          # SemanticVersion / AppRelease / 检查结果 / RemoteApp
│   ├── update_service.dart         # UpdateService 接口 + WebDavUpdateService
│   └── update_page.dart            # 「软件更新」独立页面（占位骨架）
├── feedback/
│   ├── feedback_service.dart       # FeedbackService 接口 + WebDavFeedbackService
│   └── feedback_page.dart          # 「问题反馈」独立页面（占位骨架）
└── anomaly_stats/
    ├── anomaly_stats_models.dart   # AnomalySurvey / AnomalyStatsConfig
    ├── anomaly_stats_service.dart  # AnomalyStatsService 接口 + WebDavAnomalyStatsService
    └── anomaly_stats_page.dart     # 「异常调查统计表」独立页面（占位骨架）
```

入口统一在「更多 → 通用基础模块」，三个功能各有独立页面。

## 三个模块的接口

### 1. 软件更新（`UpdateService`）

| 方法 | 说明 |
|---|---|
| `checkSelfUpdate()` | 列 `{app}/update/`，取 `{app}-v主.次.修.zip` 最大版本并比较 |
| `unlockBeta(password)` | 校验内测密码，通过后解锁「其他系列 App」发现能力 |
| `lockBeta()` | 重新锁定 |
| `betaUnlocked` | 当前是否已解锁（内存态，重启失效） |
| `discoverOtherApps()` | 解锁后列总目录 → 逐个看 `{目录}/update/`，有 `{目录}-v*.zip` 才算 App |
| `downloadReleaseZip(release, onProgress)` | 下载升级包 zip 到缓存（待下一轮实现） |
| `extractApk(zipPath)` | 流式解压只取 `.apk`（待下一轮实现） |
| `installApk(apkPath)` | 调系统安装器（待下一轮实现） |

编译参数：`COMMON_APP_CODE`（默认 `app1`）、`BETA_PASSWORD`（内测密码，默认空 = 不可解锁）。

### 2. 问题反馈（`FeedbackService`）

| 方法 | 说明 |
|---|---|
| `fetchFeedback()` | GET `{app}/feedback.txt`，404 当空文本，容忍 BOM |
| `pushFeedback(text)` | PUT 全量覆盖 `{app}/feedback.txt`（UTF-8） |

只读写本 App 自己的 `feedback.txt`；仅手动按钮触发，不自动刷新/轮询。

### 3. 异常调查统计表（`AnomalyStatsService`）

| 方法 | 说明 |
|---|---|
| `fetchConfig()` | GET `LXHL_anomaly_stats/config.json` → `surveys`（代号 → 飞书问卷链接） |

只读共享配置，忽略 `_` 注释字段，仅接受 `http(s)://` 链接；仅手动刷新。

## 接入方式

```dart
import 'common/common.dart';

final services = CommonServices.instance;
final result = await services.update.checkSelfUpdate();
```

## 编译参数（不写真凭证到仓库）

```
--dart-define=COMMON_APP_CODE=app1
--dart-define=DAV_USERNAME=...
--dart-define=DAV_PASSWORD=...
--dart-define=BETA_PASSWORD=...
```

## 下一轮要做

1. 软件更新页：检查更新、下载进度、解压安装；内测密码输入框 + 其他 App 列表、下载安装。
2. 问题反馈页：进入 GET 一次、文本框编辑、刷新/推送按钮、失败保留本地内容。
3. 异常调查统计表页：手动刷新、问卷列表、点击打开飞书链接、本地缓存兜底。
4. Android 侧：`REQUEST_INSTALL_PACKAGES` + `FileProvider`（authority 用 `${applicationId}.fileprovider`）。

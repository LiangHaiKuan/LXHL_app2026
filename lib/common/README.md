# 通用基础模块（`lib/common/`）

所有 App 都会用到的 3 个独立功能，统一收口在这里。设计依据：
`docs/手机App与坚果云盘通信架构设计.md`（v4.7，坚果云 WebDAV）。

> **对外接口与换项目接入方式见 [`INTERFACE.md`](./INTERFACE.md)**。
> `lib/common/` 作为冻结库使用：换项目只改 `lib/core/common_binding.dart`
> 里的 `kCommonAppCode`（云盘目录名），不改本目录下任何文件。

## 目录结构

```
lib/common/
├── common.dart                     # 统一导出
├── common_services.dart            # 服务容器（DI 入口：CommonServices.instance）
├── config/
│   └── common_config.dart          # App 代号、WebDAV 根地址/凭证（按需求写死）、内测密码
├── webdav/
│   ├── dav_models.dart             # DavEntry / DavException / CommonModuleException
│   ├── dav_client.dart             # DavClient 抽象接口
│   ├── dav_paths.dart              # 云端目录/文件名约定
│   └── http_dav_client.dart        # WebDAV 实现（Basic Auth / PROPFIND / GET 流式 / PUT / MKCOL）
├── update/
│   ├── update_models.dart          # SemanticVersion / AppRelease / 检查结果 / RemoteApp
│   ├── native_apk_installer.dart   # 系统安装桥接（MethodChannel: common/native_updater）
│   ├── update_service.dart         # UpdateService 接口 + WebDavUpdateService
│   └── update_page.dart            # 「软件更新」独立页面（已完整接入）
├── feedback/
│   ├── feedback_service.dart       # FeedbackService 接口 + WebDavFeedbackService
│   └── feedback_page.dart          # 「问题反馈」独立页面（已完整接入）
└── anomaly_stats/
    ├── anomaly_stats_models.dart   # AnomalySurvey / AnomalyStatsConfig
    ├── anomaly_stats_service.dart  # AnomalyStatsService 接口 + 实现（含本地缓存兜底）
    └── anomaly_stats_page.dart     # 「异常调查统计表」独立页面（已完整接入）
```

入口统一在「更多 → 通用基础模块」，三个功能各有独立页面。

## 软件更新（已完整实现）

- **自己更新**：PROPFIND `{app}/update/` → 取 `{app}-vX.Y.Z.zip` 最大版本 → 与本地 `kAppVersion` 数值比较
  → 下载 zip 到缓存（`onProgress` 进度回调，核对 Content-Length）→ 流式解压只取 `.apk`
  → `FileProvider` + 系统安装器（用户在系统弹窗点「安装」）。
- **同版本不重下**：缓存里已有同版本 zip 且大小一致直接复用（省下载流量）。
- **每天自动检查 1 次**：`autoCheckDaily()` 用 SharedPreferences 记当天日期；App 启动后调用
  （`main.dart`），有新版本弹窗提示，点「去更新」跳软件更新页。当天失败也不会再自动请求第二次。
- **内测版本**：默认只更新本 App。输入内测密码解锁（编译默认 `lxhl`，`--dart-define=BETA_PASSWORD` 可覆盖）
  → `discoverOtherApps()` 列总目录 → 逐个 PROPFIND `{目录}/update/` → 只列出 `update/` 下有
  `{目录名}-vX.Y.Z.zip` 的目录（没 `update/` 或空目录自动跳过）→ 每个 App 可下载并安装。
  解锁状态仅内存，重启需重新输入；「重新锁定」可关掉。
- **原生桥**（`ci/MainActivity.kt` 的 `common/native_updater` 通道）：
  - `extractApk`：ZipInputStream 流式解压，只取第一个 `.apk`，路径校验防 zip slip；
  - `installApk`：Android 8+ 未授权时跳「允许安装未知应用」设置页；用 `${applicationId}.fileprovider`
    共享缓存目录（`ci/AndroidManifest.xml` + `ci/file_paths.xml`，CI 构建时拷贝）。

## 问题反馈（已完整实现）

- 进入页面自动 GET `{app}/feedback.txt`（404 当空文本，容忍 BOM）显示在编辑框。
- 编辑框直接手写，顶部显示云端路径 / 编辑状态 / 字数 / 同步状态。
- 「推送（覆盖云端）」PUT 全量覆盖，UTF-8 无 BOM；推送空内容前二次确认。
- 只保留手动「刷新 / 推送」按钮，不做自动刷新 / 定时轮询（避免撞坚果云频率上限）。
- 失败提示原因，保留本地编辑内容，可稍后重试；刷新时若有未推送修改先确认放弃。

## 异常调查统计表（已完整实现）

- 进入页面 GET 共享只读 `LXHL_anomaly_stats/config.json`（忽略 `_` 注释字段，只接受 `http(s)://`）。
- 按 `surveys` 配置顺序，每个问卷一张卡片：**二维码 → 问卷代号 → 链接 → 复制链接 / 浏览器打开**；
  有多少个就显示多少个。二维码由 `qr_flutter` 本地生成，「复制链接」复制链接（二维码内容），
  「浏览器打开」用 `url_launcher` 调系统浏览器。
- 仅手动刷新；云端失败用 SharedPreferences 里上次成功的配置兜底，无缓存提示「异常统计配置暂不可用」。

## 编译参数

坚果云账号/密码/内测密码按需求直接写死在 `config/common_config.dart`
（`DAV_USERNAME` / `DAV_PASSWORD` / `BETA_PASSWORD` 仍可用 `--dart-define` 覆盖）：

```
--dart-define=APP_VERSION=1.0.0         # 版本号（软件更新比较用，与 zip 名一致）
```

目录名不再依赖 `--dart-define=COMMON_APP_CODE`：由 `lib/core/common_binding.dart`
的 `kCommonAppCode` 固定指向 `C3-4G`；库内默认值同为 `C3-4G`，
新项目只需改 `kCommonAppCode` 这一处（见 `INTERFACE.md`）。

## 已完成状态

1. 软件更新：检查 / 每日自动检查 / 下载进度 / 流式解压 / 系统安装 / 内测解锁发现其他 App。
2. 问题反馈：进入页面拉取、编辑、刷新、推送覆盖、失败保留本地内容。
3. 异常调查统计表：手动刷新、二维码、复制链接、浏览器打开、本地缓存兜底。

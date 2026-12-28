# 通用基础模块（`lib/common/`）

多个 App 共用的基础功能库，按功能拆成 **9 个子库文件夹**（每个文件夹都有接口 + README 文档）：

```
lib/common/
├── common_config.dart        # 共享配置（云盘目录名/凭证/密码；非独立功能库）
├── common_services.dart      # 服务容器（CommonServices.instance DI 入口）
├── common.dart               # 统一导出
├── README.md                 # 本说明
├── INTERFACE.md              # 对外接口汇总 + 换项目接入步骤
├── update/                   # 1. 软件更新库（UpdateService）
├── feedback/                 # 2. 问题反馈库（FeedbackService）
├── cloud_txt/                # 3. 云 TXT 文本库（CloudTxtService，多 App 共用）
├── quota/                    # 4. 本机流量配额库（TrafficQuotaService：上传100MB/下载300MB每30天，超限需密码解锁）
├── anomaly_stats/            # 5. 异常调查统计表库（AnomalyStatsService）
├── csv_upload/               # 6. CSV 表格自动上传库（CsvUploadService）
├── config_sync/              # 7. 通用配置上传/下载库（ConfigSyncService）
├── webdav/                   # 8. 坚果云 WebDAV 接口库（DavClient）
└── debug/                    # 9. 调试模块库（DebugService：日志/崩溃/点击/长按定位/调试页）
```

> **冻结库约定**：换项目只改 `lib/core/common_binding.dart` 的 `kCommonAppCode`
> （云盘目录名），不改 `lib/common/` 下任何文件。对外接口详见 [`INTERFACE.md`](./INTERFACE.md)。

## 各子库文档

| 子库 | 接口 | 云端路径 | 文档 |
|---|---|---|---|
| 软件更新 | `UpdateService` | `{app}/update/{app}-vX.Y.Z.zip` | [update/README.md](update/README.md) |
| 问题反馈 | `FeedbackService` | `{app}/feedback.txt` | [feedback/README.md](feedback/README.md) |
| 云 TXT 文本 | `CloudTxtService` | `LXHL_app_data/云TXT文本.TXT`（所有 App 共用一份） | [cloud_txt/README.md](cloud_txt/README.md) |
| 本机流量配额 | `TrafficQuotaService` | 仅本机统计（无云端文件） | [quota/README.md](quota/README.md) |
| 工厂异常统计表 | `AnomalyStatsService` | `LXHL_anomaly_stats/config.json`（共享只读） | [anomaly_stats/README.md](anomaly_stats/README.md) |
| CSV 表格自动上传 | `CsvUploadService` | `{app}/CSV/{YYYY-MM}/{文件名}.csv` | [csv_upload/README.md](csv_upload/README.md) |
| 通用配置上传/下载 | `ConfigSyncService` | `{app}/config/default.json` | [config_sync/README.md](config_sync/README.md) |
| 坚果云接口 | `DavClient` | 相对 `LXHL_app_data/` | [webdav/README.md](webdav/README.md) |
| 调试模块 | `DebugService` | 仅本机/局域网（无云端文件） | [debug/README.md](debug/README.md) |

## 新增功能要点

- **调试模块**（原 `lib/debug/` 整体迁入 `lib/common/debug/`，调试页/自检/使用说明/更新记录一起收口）：
  App 通过 `CommonServices.instance.debug`（`DebugService`）启动 `start()` / 查询 `running/address`，
  日志用 `L.i/w/e`；模块内不依赖宿主项目 `core/env.dart`，只从 `DebugConfig.current` 读名字/版本/分支；
  随 `lib/common/` 整目录拷走即可复用到新 App，解耦检查：`lib/common/debug/` 内无向上跳出本目录的 import。
  子库文档见 [debug/README.md](debug/README.md)。

- **云 TXT 文本**：所有 App 共用 `LXHL_app_data/云TXT文本.TXT` 一份纯文本，用法与问题反馈一致
  （进入页面自动拉取 → 编辑 → 推送全量覆盖云端，只有手动按钮，不做自动刷新/轮询）；
  `CommonServices.instance.cloudTxt` 提供 `fetchText` / `pushText`；
  页面「更多 → 通用基础模块 → 云TXT文本」。
- **本机流量配额**：坚果云查不到账号真实剩余流量（网页接口只认网页 Cookie，401），
  改为本机统计本 App 通过 WebDAV 实际收发的字节：每个 App 每 30 天重置一次，
  上传上限 100 MB、下载上限 300 MB；任一方向超限后所有云盘请求被拦（`DavException(499)`），
  到「更多 → 本机流量」输入密码（默认 `lhk`）解锁，放行 24 小时（24 小时内免输密码）；
  `CommonServices.instance.trafficQuota`（`TrafficQuotaService`），不再弹启动浮窗。

- **CSV 自动上传**：App 层云端导出写完调用 `CommonServices.instance.csvUpload.registerDirectory(path)` 登记目录并立即触发上传；
  默认开启，启动补传、失败 30 秒重试（不再 10 分钟周期轮询）；本地记录表 `common/csv_upload/ledger.csv` 保证不重复不遗漏；
  上传后不删本地、不解析 CSV；页面「更多 → 通用基础模块 → CSV表格自动上传」。
- **通用配置上传/下载**：只做 `{app}/config/default.json` 原文读写，不解析 JSON；
  下载保存到本地 `common/config_sync/default.json`；上传需输入密码（默认 `lhk`，`CONFIG_SYNC_PASSWORD` 可覆盖）；
  页面「更多 → 通用基础模块 → 通用配置上传/下载」。

## 编译参数

坚果云账号/密码/内测密码/配置上传密码默认写死在 `common_config.dart`：

```
--dart-define=APP_VERSION=1.0.0         # 版本号（软件更新比较用，与 zip 名一致）
```

目录名由 `lib/core/common_binding.dart` 的 `kCommonAppCode` 指向 `C3-4G`（库内默认兜底同为 `C3-4G`）。

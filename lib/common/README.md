# 通用基础模块（`lib/common/`）

多个 App 共用的基础功能库，按功能拆成 **8 个子库文件夹**（每个文件夹都有接口 + README 文档）：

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
├── quota/                    # 4. 坚果云流量查询库（CloudQuotaService，接口占位 + 启动浮窗）
├── anomaly_stats/            # 5. 异常调查统计表库（AnomalyStatsService）
├── csv_upload/               # 6. CSV 表格自动上传库（CsvUploadService）
├── config_sync/              # 7. 通用配置上传/下载库（ConfigSyncService）
└── webdav/                   # 8. 坚果云 WebDAV 接口库（DavClient）
```

> **冻结库约定**：换项目只改 `lib/core/common_binding.dart` 的 `kCommonAppCode`
> （云盘目录名），不改 `lib/common/` 下任何文件。对外接口详见 [`INTERFACE.md`](./INTERFACE.md)。

## 各子库文档

| 子库 | 接口 | 云端路径 | 文档 |
|---|---|---|---|
| 软件更新 | `UpdateService` | `{app}/update/{app}-vX.Y.Z.zip` | [update/README.md](update/README.md) |
| 问题反馈 | `FeedbackService` | `{app}/feedback.txt` | [feedback/README.md](feedback/README.md) |
| 云 TXT 文本 | `CloudTxtService` | `LXHL_app_data/云TXT文本.TXT`（所有 App 共用一份） | [cloud_txt/README.md](cloud_txt/README.md) |
| 坚果云流量查询（占位） | `CloudQuotaService` | 网页接口 `getUserInfo`（需网页 Cookie，默认未配置） | [quota/README.md](quota/README.md) |
| 工厂异常统计表 | `AnomalyStatsService` | `LXHL_anomaly_stats/config.json`（共享只读） | [anomaly_stats/README.md](anomaly_stats/README.md) |
| CSV 表格自动上传 | `CsvUploadService` | `{app}/CSV/{YYYY-MM}/{文件名}.csv` | [csv_upload/README.md](csv_upload/README.md) |
| 通用配置上传/下载 | `ConfigSyncService` | `{app}/config/default.json` | [config_sync/README.md](config_sync/README.md) |
| 坚果云接口 | `DavClient` | 相对 `LXHL_app_data/` | [webdav/README.md](webdav/README.md) |

## 新增功能要点

- **云 TXT 文本**：所有 App 共用 `LXHL_app_data/云TXT文本.TXT` 一份纯文本，用法与问题反馈一致
  （进入页面自动拉取 → 编辑 → 推送全量覆盖云端，只有手动按钮，不做自动刷新/轮询）；
  `CommonServices.instance.cloudTxt` 提供 `fetchText` / `pushText`；
  页面「更多 → 通用基础模块 → 云TXT文本」。
- **坚果云流量浮窗（占位）**：每次打开 App 顶部浮窗 2 秒显示「本月剩余上传/下载流量」；
  接口 `CommonServices.instance.cloudQuota.fetchMonthlyTraffic()` 已留好（网页 `getUserInfo`
  的 `freeUpRate`/`freeDownRate`），但该接口只认网页登录 Cookie、不认 WebDAV 应用密码，
  默认 `jianguoWebCookie` 为空 → 显示 `--（暂未接入）`；打包传 `--dart-define=JIANGUO_WEB_COOKIE=...` 即可启用。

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

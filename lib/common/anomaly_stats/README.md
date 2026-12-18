# 工厂异常统计表库（`lib/common/anomaly_stats/`）

职责：读取云端共享只读配置 `LXHL_anomaly_stats/config.json`，按顺序展示问卷二维码、代号、链接、复制链接、浏览器打开。
入口：更多 → 通用基础模块 → 工厂异常统计表；进入前需输入密码 **`lxhl`**（`lib/pages/more_page.dart` 校验）。

## 接口（`AnomalyStatsService`）

```dart
abstract class AnomalyStatsService {
  /// 从云端拉取共享配置；成功后把原始文本写入本地缓存（SharedPreferences）。
  Future<AnomalyStatsConfig> fetchConfig();

  /// 读取上次成功拉取的本地缓存；没有或损坏返回 null。
  Future<AnomalyStatsConfig?> loadCachedConfig();
}
```

调用入口：`CommonServices.instance.anomalyStats`。

## 配置约定

- 路径：`LXHL_app_data/LXHL_anomaly_stats/config.json`（所有 App 共用、只读不写）
- `surveys` 为 `代号 → 问卷链接` 的 Map，按配置顺序解析，未知字段忽略
- 忽略 `_` 开头的注释字段
- 链接只接受 `http://` / `https://`

## 页面

`AnomalyStatsPage(services: services)`：

- 仅进入页面/手动「刷新」时 GET，不做自动刷新或定时轮询
- 每个问卷一张卡片：二维码（`qr_flutter` 本地生成）→ 代号 → 链接 →
  「复制链接」（写入剪贴板）→「浏览器打开」（`url_launcher`）
- 云端失败用 SharedPreferences 缓存兜底；无缓存提示「异常统计配置暂不可用」

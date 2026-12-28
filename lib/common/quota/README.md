# 本机流量配额库（`lib/common/quota/`）

职责：**本机统计本 App 通过坚果云 WebDAV 实际收发的字节**，每个 App 每 30 天一个周期：
- 上传上限 **100 MB**、下载上限 **300 MB**；
- 任一方向超限后，`HttpDavClient` 在请求发出前拦截（抛
  `DavException(499, ...)`，`kDavTrafficQuotaExceededCode`），提示去「更多 → 本机流量」；
- 输入解锁密码（`CommonConfig.trafficUnlockPassword`，默认 `lhk`）后 **放行 24 小时**（24 小时内免输密码）；
  到期仍超限则重新拦截；
- 每 30 天自动清零重计（从首次记录算起）；页面「更多 → 本机流量」可看周期/已用/剩余并解锁。

> 为什么不用坚果云真实流量：坚果云没有公开流量查询 API；网页
> `getUserInfo` 只认网页登录 Cookie、不认 WebDAV 应用密码（实测 401）。
> 所以改为本机统计 + 本地限额，目的是防止反复下载/上传把账号流量刷爆。

## 接口（`TrafficQuotaService`）

```dart
class TrafficQuotaSnapshot {
  int get periodStartMs; int get uploadUsedBytes; int get downloadUsedBytes;
  int get uploadLimitBytes; int get downloadLimitBytes; int get periodDays;
  int get unlockUntilMs; int get nowMs;
  DateTime get periodStart; DateTime get periodEnd; DateTime? get unlockUntil;
  int get uploadRemainingBytes; int get downloadRemainingBytes;
  bool get uploadExceeded; bool get downloadExceeded; bool get isExceeded;
  bool get unlocked;  // 解锁放行期（24h）内
  bool get blocked;   // 已超限且未解锁 → 需密码
}

abstract class TrafficQuotaService {
  int get uploadLimitBytes;      // 默认 100 MB
  int get downloadLimitBytes;    // 默认 300 MB
  int get periodDays;            // 默认 30 天
  Duration get unlockDuration;   // 默认 24 小时（输一次密码 24 小时内免输）
  Future<TrafficQuotaSnapshot> snapshot();
  Future<void> recordUpload(int bytes);
  Future<void> recordDownload(int bytes);
  Future<bool> unlock(String password);  // 密码正确 → 放行 24h，返回 true
  Future<String?> blockReason();         // 被拦截时的提示文案；可继续返回 null
}

String formatTrafficBytes(int bytes);    // B / KB / MB / GB 显示
```

调用入口：`CommonServices.instance.trafficQuota`。

## 实现

- `LocalTrafficQuotaService`：SharedPreferences 持久化（键前缀 `common_traffic_`：
  `period_start_ms` / `upload_used_bytes` / `download_used_bytes` / `unlock_until_ms`），
  内存缓存 + 懒加载；每 30 天滚动重置。
- `HttpDavClient` 在**每个请求发出前**调 `blockReason()`，超限未解锁直接抛
  `DavException(kDavTrafficQuotaExceededCode=499, 提示文案)`；请求结束后把实际
  收发的正文字节记入 `recordUpload/recordDownload`：
  - PROPFIND：请求 XML 字节（上传）+ 响应体（下载）；
  - GET / 下载文件：响应体/流式实际接收字节（下载）；
  - PUT / putText：请求体（上传）+ 响应体（下载）；
  - MKCOL：响应体（下载）。
  统计为近似正文字节，不含 HTTP 头。

## 页面

- `TrafficQuotaPage(services: services)`（更多 → 本机流量）：
  本周期起止日期、状态（正常 / 已超限需解锁 / 已解锁至某时刻）、
  上传/下载进度条（已用、剩余、百分比）、「输入密码解锁」按钮（密码错误提示）。
- 更多页「本机流量」条目直接显示当前已用（上传 x/100MB · 下载 y/300MB）与状态。
- 启动时**不再弹流量浮窗**（原来的占位 `CloudQuotaService` / `quota_toast.dart` 已删除）。

# 坚果云流量查询库（`lib/common/quota/`，占位）

职责：查询坚果云账号**本月剩余上传 / 下载流量**，供 App 启动时顶部浮窗展示 2 秒（不阻塞操作）。

## 现状（占位）

- 坚果云没有公开的流量查询 API；网页接口
  `https://www.jianguoyun.com/d/ajax/userop/getUserInfo?start=1`
  只认**网页登录 Cookie**，不认 WebDAV 应用密码（Basic Auth 会返回 401）。
- 因此默认 `CommonConfig.jianguoWebCookie` 为空：`fetchMonthlyTraffic()` **不发请求、返回 null**，
  浮窗显示 `上传：--　下载：--（暂未接入）`。
- 以后需要启用真实流量：打包时注入
  `--dart-define=JIANGUO_WEB_COOKIE="<浏览器请求头里的完整 Cookie>"` 即可，
  接口会解析返回 JSON 里的 `freeUpRate`（剩余上传字节）/ `freeDownRate`（剩余下载字节）。
  Cookie 过期或查询失败同样返回 null（显示占位，不崩溃）。

## 接口（`CloudQuotaService`）

```dart
class CloudTrafficQuota {
  final int? uploadRemainingBytes;    // 本月剩余上传流量（字节）
  final int? downloadRemainingBytes;  // 本月剩余下载流量（字节）
}

abstract class CloudQuotaService {
  Future<CloudTrafficQuota?> fetchMonthlyTraffic();
}
```

调用入口：`CommonServices.instance.cloudQuota`。

## 启动浮窗

`showCloudQuotaToast(context, CommonServices.instance.cloudQuota)`（`quota_toast.dart`）：

- App 打开（`HomeShell.initState`）调一次；查询完在顶部居中浮出，**2 秒后自动消失**；
- `IgnorePointer` 包装，不拦截触摸，不阻塞启动/自动检查更新；
- 只在启动时查询一次，不做定时轮询。

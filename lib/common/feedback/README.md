# 问题反馈库（`lib/common/feedback/`）

职责：读写每个 App 自己的一份纯文本反馈文件 `{app}/feedback.txt`。只保留手动刷新/推送，不做自动刷新或轮询。

## 接口（`FeedbackService`）

```dart
abstract class FeedbackService {
  Future<String> fetchFeedback();        // GET {app}/feedback.txt；404 当空文本
  Future<void> pushFeedback(String text); // PUT 全量覆盖；UTF-8 无 BOM
}
```

调用入口：`CommonServices.instance.feedback`。

## 云端约定

- 路径：`{app}/feedback.txt`，每个 App 各自一份、互不影响
- 拉取：忽略 UTF-8 BOM；文件不存在（404）返回空串
- 推送：全量覆盖，不做追加/合并/校验
- 仅用户点按钮时发请求，避免撞坚果云 600 次/30 分钟频率上限

## 页面

`FeedbackPage(services: services)`：

- 进入页面自动拉取一次，显示在编辑框
- 顶部显示云端路径 / 编辑状态 / 字数 / 同步状态
- 只保留手动「刷新（拉取云端）」「推送（覆盖云端）」按钮
- 推送空内容前二次确认；失败保留本地编辑内容，可稍后重试
- 刷新时若有未推送修改先确认放弃

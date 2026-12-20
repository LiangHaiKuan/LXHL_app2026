# 云 TXT 文本库（`lib/common/cloud_txt/`）

职责：读写**所有 App 共用一份**的纯文本文件 `LXHL_app_data/云TXT文本.TXT`。
用于在自己写的多个 App 之间传一些 TXT 文本；用法与「问题反馈」完全一致（先拉取 → 编辑 → 推送覆盖），
区别只是**问题反馈每个 App 各自一份**，这里是**共用一份**。

## 接口（`CloudTxtService`）

```dart
abstract class CloudTxtService {
  Future<String> fetchText();          // GET 云TXT文本.TXT；404 当空文本
  Future<void> pushText(String text);  // PUT 全量覆盖；UTF-8 无 BOM
}
```

调用入口：`CommonServices.instance.cloudTxt`。

## 云端约定

- 路径：总目录下 `LXHL_app_data/云TXT文本.TXT`（不放在任何 `appN/` 里，所有 App 共用一个文件）
- 拉取：忽略 UTF-8 BOM；文件不存在（404）返回空串
- 推送：全量覆盖，不做追加/合并/校验
- 仅用户点按钮时发请求，不做自动刷新 / 定时轮询
- 文件名含中文：由 `CommonConfig.davUri` 对每个路径段做 UTF-8 百分号编码（架构文档 §5）
- 总目录下的文件不会被「更多应用」App 发现流程当成 App（发现只看子目录）

## 页面

`CloudTxtPage(services: services)`（入口：更多 → 通用基础模块 → 云TXT文本）：

- 进入页面自动拉取一次，显示在编辑框
- 顶部显示云端路径 / 编辑状态 / 字数 / 同步状态
- 只保留手动「刷新（拉取云端）」「推送（覆盖云端）」按钮
- 推送空内容前二次确认；失败保留本地编辑内容，可稍后重试
- 刷新时若有未推送修改先确认放弃

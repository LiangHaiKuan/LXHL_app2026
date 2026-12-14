# `lib/api/` —— 平台接口唯一对接层

> 一句话：**平台说改接口就改接口，你只要改这个文件夹，别的地方一行都不用动。**

业务代码（`pages/`、`services/`、`main.dart`）只认 `ApiClient` 的方法名和
`DeviceInfo` 的字段名，不认识任何 URL、JSON 字段名、状态码数字。

---

## 目录结构

| 文件 | 管什么 | 换平台时改它吗 |
|---|---|---|
| `api.dart` | 唯一对外入口（barrel） | ❌ 不改 |
| `endpoints.dart` | 域名后的**路径**、HTTP 头名、分页参数名、MQTT topic 模板 | ✅ 常改 |
| `fields.dart` | **JSON 字段名** + 状态值语义（0=离线 / 1=在线 …） | ✅ 常改 |
| `parsing.dart` | 报文**结构**解释（嵌套几层、rawPayload 是对象还是字符串） | ✅ 有时改 |
| `transport.dart` | 登录、token、401 重登、重试、单平台 HTTP 收发 | ⚠️ 换鉴权才改 |
| `gateway.dart` | 门面：把上面几层拼成 `queryDevice` / `sendStandardCommand` … | ⚠️ 加减接口才改 |

---

## 平台改了什么 → 改哪个文件

### 1. 只换了域名 / 端口 / 路径前缀
不用改代码。App 里「更多 → 平台管理 → 编辑」改 `baseUrl` 即可。

### 2. 路径变了（比如 `/iot/recording/slice-page` 改成 `/iot/recording/page`）
改 `endpoints.dart` 的 `ApiPath`。只改一行。

### 3. 分页参数名变了（`pageNo` → `pageNum`）
改 `endpoints.dart` 的 `ApiParam`。

### 4. 返回的 JSON 字段名变了（`4g_rssi` → `rssi`、`deviceVer` → `fwVersion`）
改 `fields.dart` 的 `PlatformField`。**全工程只有这一个地方出现裸字段名。**

### 5. 状态值语义变了（`onlineStatus` 从 `2=从未上线` 改成 `3=从未上线`）
改 `fields.dart` 的 `OnlineStatus` / `RecordStatus` / `AckStatus`。

### 6. 报文结构变了（比如 `data.list` 改成 `data.records`）
改 `parsing.dart` 里的 `pickHeartbeat` / `parseRawPayload`，
或 `gateway.dart` 里 `_rows()` 那一行（取列表的位置）。

### 7. 登录方式变了（Bearer → 签名 / OAuth）
改 `transport.dart` 的 `PlatformSession.login()` 和 `headers()`。

### 8. 多了一个新接口 / 删了一个接口
改 `gateway.dart`：加/删一个方法，`ApiPath` 里加/删路径常量。

---

## 硬规矩（改这个文件夹时必须遵守）

1. **`api/` 不许 import `pages/`、`services/`、`widgets/`。**
   依赖方向只能是 `页面/流程 → api → core`。
2. **`api/` 只允许 import `../core/` 和 `../data/models.dart`。**
   `data/models.dart` 反过来 import `api/fields.dart` 取字段名常量，
   这是唯一允许的"回头路"，因为它只取常量、不调接口。
3. **业务代码里不许再出现裸字段名字符串**：`'4g_rssi'`、`'deviceVer'`、
   `'onlineStatus' == 2` 这类一律走 `PlatformField` / `OnlineStatus`。
4. **改完跑一次云编译**（本地没有 Dart SDK，`flutter analyze` 在 CI 里跑）。

---

## 快速自检

改完接口层后，问自己三个问题：

- [ ] `grep "'4g_rssi'" lib/` 有结果吗？结果只应该出现在 `lib/api/fields.dart`
      （`pages/command_page.dart` 里那几处是**导出 CSV 的表头标签**，不是解析，可以保留）。
- [ ] `grep "'/iot/" lib/` 有结果吗？结果只应该出现在 `lib/api/endpoints.dart`。
- [ ] 页面里还有 `== 2` 这种魔法状态值吗？应该改成 `OnlineStatus.never`。

三条都干净，说明解耦做到了。

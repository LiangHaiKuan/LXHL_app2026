# 发版流程 · 用户做什么 / AI 做什么

> 适用：`C3-4G 量产工具` 每次发新版（版本号 +0.1）。
> 放在两处（内容相同）：坚果云 `LXHL_app_data/C3-4G/update/发版流程-人与AI分工.md`、仓库 `lib/common/update/发版流程-人与AI分工.md`。
> 忘了流程时看这份就行，不用翻聊天记录。

---

## 一、先说规则（为什么这么干）

| 规则 | 说明 |
|---|---|
| 版本号每次 +0.1 | 如 `2.2.0 → 2.3.0 → 2.4.0`；三处必须一致：`pubspec.yaml` 的 `version:`、`.github/workflows/build-apk.yml` 的 `--dart-define=APP_VERSION`、`lib/core/app_info.dart` 默认值 |
| 升级包命名 | `C3-4G-vX.Y.Z.zip`，**必须等于包内 APK 的 `versionName`**（否则手机装完版本号还是旧的，会反复提示更新） |
| 云端放哪 | 坚果云 `LXHL_app_data/C3-4G/update/` **根目录**；旧包拖进 `update/history/` |
| App 怎么找更新 | 只扫 `update/` 根目录（不递归），认 `C3-4G-v数字.数字.数字.zip`（或 `.apk`），取**版本号最高**的；`history/` 里的不读 |
| 什么时候提示更新 | 云端最高版本 > 手机当前安装版本的 `versionName` → 提示；否则「已是最新版本」 |
| 更新记录 | 云端 `LXHL_app_data/C3-4G/update/更新记录.txt`；App 原样整段展示，**不解析不修饰**；新版本写最上面、旧版本在后面；第二行单独一行写 zip 文件名 |
| 更新记录入口 | 更多 → 软件更新 →「查看更新记录」「查看更新内容」；App 启动每日自动检查发现新版本时弹窗里也会带上 |

云端 `update/` 目录最终长这样：

```
LXHL_app_data/C3-4G/update/
├── 更新记录.txt                      ← AI 维护（新版本在最前）
├── 发版流程-人与AI分工.md            ← 本文档
├── C3-4G-v2.3.0.zip                  ← 用户上传，只留最新一个在根下
└── history/
    ├── C3-4G-v2.2.0.zip              ← 旧包归档，App 不读
    └── ...
```

---

## 二、每次发版的完整流程（照着做）

| # | 步骤 | 谁做 | 怎么做 |
|---|---|---|---|
| 1 | 改代码 / 加功能 | **AI** | 在 `E:\project\LXHL_Branches\C3-4G量产工具\wt-c3-4g` 修改 |
| 2 | 版本号 +0.1 | **AI** | 同步改三处（见上表），并更新 `assets/changelog.md` |
| 3 | 提交 + 推送 GitHub | **AI** | 本目录 `git commit`，再用 `python ~/.workbuddy/tools/lhk-push/push_api.py "E:\project\LXHL_Branches\C3-4G量产工具\wt-c3-4g"` 推送（本机直接 git push 会失败） |
| 4 | 等 GitHub Actions 云编译 | **AI** | 工作流 `Build C3-4G APK`，**全部绿**才算成功；失败则看日志修代码重推 |
| 5 | 更新云端 `更新记录.txt` | **AI** | WebDAV 拉下来 → 在最前面插入新版本段落（第二行写 `C3-4G-vX.Y.Z.zip`）→ 全量 PUT 覆盖 |
| 6 | 下载编译产物 APK | **用户** | 打开 GitHub → Actions → 成功的运行 → 页面底部 Artifacts 下载 `c3-4g-production-tool-apk` |
| 7 | 改名为 zip | **用户** | 把下载的 APK 改名为 **`C3-4G-vX.Y.Z.zip`**（版本号抄云端 `更新记录.txt` 第二行，**一个字母都别错**） |
| 8 | 上传坚果云 | **用户** | 手动上传到坚果云 `LXHL_app_data/C3-4G/update/` **根目录下**（不是 history） |
| 9 | 旧包拖走 | **用户** | 把上一个版本的 zip 拖进 `update/history/`，根目录只留最新一个 |
| 10 | 手机验证 | **用户** | 打开 App → 更多 → 软件更新 →「检查更新」，应看到新版本号 + 更新记录；点下载并安装 |

> 第 6~9 步只有用户能做（下载 artifact、改文件名、上传坚果云），AI 不代为下载 APK。

---

## 三、AI 每次负责的事（清单）

1. **写功能**：只在当前 worktree `wt-c3-4g` 改，不切分支、不 rebase、不 reset。
2. **升版本 +0.1**，三处同步：
   - `pubspec.yaml`：`version: X.Y.Z+n`（n 顺带 +1）
   - `.github/workflows/build-apk.yml`：`--dart-define=APP_VERSION=X.Y.Z`
   - `lib/core/app_info.dart`：默认值 `'X.Y.Z'`
   - `assets/changelog.md`：顶部加一段新版本说明
3. **提交 + 推送**：`git commit` 后跑 `push_api.py <wt-c3-4g 目录>`；然后用脚本查 Actions 运行号、等编译结果。
4. **更新云端更新记录**：WebDAV `GET/PUT https://dav.jianguoyun.com/dav/LXHL_app_data/C3-4G/update/更新记录.txt`（Basic 认证、中文文件名要 URL 编码），新的写最前，旧的原样保留。
5. **告知用户**：本次的版本号、zip 应叫什么名、Actions 运行号和结果。

## 四、用户每次负责的事（清单）

1. Actions 页面下载 artifact（`c3-4g-production-tool-apk`）。
2. 改名为 `C3-4G-vX.Y.Z.zip`（抄 `更新记录.txt` 第二行）。
3. 上传到坚果云 `LXHL_app_data/C3-4G/update/` 根目录。
4. 旧版本 zip 拖进 `update/history/`。
5. 手机打开 App 检查更新、下载安装。

---

## 五、`更新记录.txt` 格式（AI 写）

- 新版本在最前面，旧版本保留在后面，不删。
- 每个版本一块，中间空一行。
- 第一行：`vX.Y.Z`
- 第二行：`C3-4G-vX.Y.Z.zip`（**单独一行，方便直接复制改名**）
- 后面：更新内容（行首 `- `）
- 纯文本 UTF-8，不要表格/特殊符号，App 原样整段显示。

示例：

```
v2.3.0
C3-4G-v2.3.0.zip
- 新增 xxx 功能
- 修复 xxx 问题
- 版本号每次发版 +0.1（本次 2.3.0）

v2.2.0
C3-4G-v2.2.0.zip
- 新增「云TXT文本」…
```

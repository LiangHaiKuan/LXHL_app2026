# docs/ 里有什么（通用文档，整个仓库共享）

这套文档和 `tools/` 一样是**公共资产**：每个分支都有同一份，改一次、同步一遍，全仓库生效。
里面不写任何具体业务的参数和流程，所以放在哪条分支都不会「不对」。

| 文档 | 什么时候翻 |
|---|---|
| `调试手册.md` | 调试链路通不了；想搞明白 App 内日志页 / 局域网日志 / adb logcat 三条通道各管一段 |
| `日志怎么用.md` | 忘了开机三步，快速捡回来（一两分钟） |
| `AI-读日志.md` | 让 AI 读 `tools\logs\latest.log` 排故的固定套路（AI 和你都按这个走，结果才对得上） |
| `手机App与坚果云盘通信架构设计.md` | 手机 App 用坚果云盘 WebDAV 存 CSV / 读配置 / 发升级包 / 跨 App 发现；目录规范、流量与频率上限、接入流程 |

`tools/` 里的脚本同上：`看日志.py`（收日志）、`安装APK.py`、`查看系统日志.py`、
`装adb.py`、`_console.py`（编码）、`_common.py`（公共函数）。**不要在某个分支单独改它们**，
要改就先改 `main`，再同步下去，否则六条分支会各长一个样、越修越乱。

---

## 一、项目自己的文档放哪

规矩三条：

1. **文件名叫 `项目-xxx.md`**，例如 `项目-烧录流程.md`、`项目-C3组装测试.md`、`项目-OTA协议.md`
2. **只加在自己那条分支**，不要往 `main` 放 —— 放 main 会被同步到别的项目，污染别人的 docs
3. **通用文档里不写具体 App 名 / 包名 / 业务参数**，一律用 `<包名>`、`<App名>` 占位。
   要写具体值，写进 `项目-xxx.md`

> 同步时的保护规则：只覆盖 `docs/` 下的**通用三篇 + 本文件**，
> `项目-*.md` 一律跳过。所以项目文档永远不会被同步冲掉。

---

## 二、怎么从 main 同步到其它分支

**注意本机 `git push` 会静默失败**（代理只放行 `api.github.com`），
推送必须走仓库外的 API 脚本（见根目录 `禁止同步-GitHub操作与密钥.md` §4.3）：

```
C:\Users\123\.workbuddy\tools\lhk-push\push_api.py
C:\Users\123\.workbuddy\tools\lhk-push\push_new_branch.py
```

标准流程（以同步到 `蓝牙批量下发指令` 为例）：

```bash
cd /e/project/flutter_hello_demo
git worktree add C:/tmp/sync_分支 蓝牙批量下发指令      # 1. 给目标分支开一个工作区

# 2. 把 main 的通用文件复制过去（不要 cp 整个 docs/，会盖掉 项目-*.md）
git show main:tools/_common.py     > C:/tmp/sync_分支/tools/_common.py
# ……tools/ 和 docs/ 下的通用文件逐个照此复制
# 或者用 git checkout：
git --work-tree=C:/tmp/sync_分支 checkout main -- tools docs

# 3. 提交
cd C:/tmp/sync_分支 && git add -A && git commit -m "同步通用工具与通用文档（来自 main）"

# 4. 推送（走 API，不是 git push）
C:/Users/123/.workbuddy/binaries/python/versions/3.13.12/python.exe \
  C:/Users/123/.workbuddy/tools/lhk-push/push_api.py C:/tmp/sync_分支 蓝牙批量下发指令

# 5. 收尾：删工作区 + 本地分支指针跟上远端
cd /e/project/flutter_hello_demo && git worktree remove --force C:/tmp/sync_分支
git update-ref refs/heads/蓝牙批量下发指令 <上一步返回的提交号>
```

**每次 push 都会触发一次云编译**（约 3~5 分钟）。同步六条分支 = 六次编译，
顺便当一次回归验证：**全绿就说明通用工具换过去没把哪条分支弄坏。**

### 同步后必查一条（血泪）

```bash
git ls-tree -r --name-only HEAD -- tools | wc -l    # 必须是 8
```

**每条约分支的 `.gitignore` 不一样，可能把公共文件挡出去。** 真实踩过：
`Ble调试助手` 分支里有一条 `_*`（屏蔽下划线开头的临时文件），
把 `tools/_common.py` 和 `tools/_console.py` 一起忽略了 —— 结果那个分支的
`tools/` 只有 6 个文件，所有脚本第一行 `import _console` 直接崩。

修法是在那条分支的 `.gitignore` 里加例外：

```
# tools 里的公共模块是正式代码，不受 _* 规则影响
!/tools/_common.py
!/tools/_console.py
```

同理，任何 `*`、`*.py`、`_*` 这类宽规则，同步完都要复查一遍 tools 是否 8 个文件。

---

## 三、别做的事

- 不要在某个分支上「顺手改一下」`tools/_console.py` 这种公共文件 —— 下次同步会被 main 覆盖，等于白改
- 不要把 `tools/logs/`、`tools/config.json` 提交（`.gitignore` 已经挡住，别用 `-f`）
- 不要在通用文档里写死手机 IP、客户内网地址、签名口令

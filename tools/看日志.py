#!/usr/bin/env python3
"""看手机日志。

用法
----
    右键这个文件 → 用 Python 运行（或双击，如果已关联 .py）

    想只收某台手机：先在这个窗口里按提示选，或者直接改下面
    DEFAULT_ARGS 那一行。

它做什么
--------
1. 自动在局域网里找跑着本 App 的手机（UDP 广播）
2. 连上去（TCP），先收最近 3000 行历史，再实时收
3. 同时把日志写进 tools/logs/latest.log —— AI 直接读这个文件
4. 屏幕上用颜色区分级别，Ctrl+C 退出

为什么不用 bat 了
----------------
中文 Windows 的 cmd 按代码页解释输出，而 Python 按 UTF-8 输出，
两边一不一致就是满屏乱码，且从 bat 里修不干净（环境变量在别处被改过
就绕过去了）。现在全程 Python，开头 _console.setup() 把代码页和编码
一起钉死，不再受环境影响。
"""
from __future__ import annotations

import os
import sys

# 编码必须在 import 其他任何东西之前调好
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402

# 想固定参数就改这里，例如 ["--all"] 一次收所有手机
DEFAULT_ARGS: list[str] = []


def main() -> int:
    script = os.path.join(C.HERE, "logview.py")
    if not os.path.isfile(script):
        C.err("找不到 logview.py（应该和本文件在同一个目录）")
        return 1

    # logview.py 用 sys.argv 解析参数，这里把"本脚本收到的参数"换个形式传过去
    argv_backup = sys.argv[:]
    try:
        sys.argv = [script] + (DEFAULT_ARGS + sys.argv[1:])

        # 让 logview.py 里的相对路径仍然以仓库根为准
        os.chdir(C.ROOT)

        # 用 exec 在同一个进程里跑，这样 Ctrl+C 和颜色都正常
        import io
        src = io.open(script, encoding="utf-8").read()
        g = {
            "__name__": "__main__",
            "__file__": script,
            "__builtins__": __builtins__,
        }
        exec(compile(src, script, "exec"), g)
        return 0
    except KeyboardInterrupt:
        print()
        C.info("已退出")
        return 0
    except SystemExit as e:
        return int(e.code or 0)
    finally:
        sys.argv = argv_backup


if __name__ == "__main__":
    code = 1
    try:
        code = main()
    except Exception as e:
        C.err("出错了：%s" % e)
        import traceback
        traceback.print_exc()
    _console.pause()
    sys.exit(code)

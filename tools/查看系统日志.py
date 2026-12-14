#!/usr/bin/env python3
"""看 Android 系统日志（adb logcat）。要完整崩溃堆栈时用这个。

用法
----
    右键运行即可，按提示选看哪一种。

为什么要有这个
------------
手机上本 App 的日志通道只收 App 自己打的日志，看不到系统层的：
引擎崩了、内存不够被系统杀、权限被拒 ---- 这些只有 logcat 能看到。

三种模式
--------
1. 本 App 的（按包名或进程过滤，最干净）
2. 只看崩溃（Fatal / AndroidRuntime / DEBUG）
3. 全部（很吵，但什么都有）
"""
from __future__ import annotations

import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402


def _pkg() -> str:
    ident = C.load_identity()
    return "%s.%s" % (ident.get("org", "com.lhk"), ident.get("package", "lhk_base"))


def stream(adb: str, dev: str, cmd: list[str], keep: "re.Pattern[str] | None") -> None:
    """跑 logcat，可选地用 Python 过滤。Ctrl+C 干净退出。"""
    proc = None
    try:
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
        )
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.rstrip("\r\n")
            if keep is not None and not keep.search(line):
                continue
            print(_console.safe(line), flush=True)
    except KeyboardInterrupt:
        print()
        C.info("已停止")
    except Exception as e:
        C.err("抓日志失败：%s" % e)
    finally:
        if proc is not None:
            try:
                proc.terminate()
            except Exception:
                pass


def main() -> int:
    adb = C.find_adb()
    if not adb:
        C.err("找不到 adb。先运行「装adb.py」。")
        return 1

    dev = C.require_device(adb)
    if not dev:
        return 1

    pkg = _pkg()

    C.title("系统日志（logcat）")
    C.info("这是 Android 系统层的日志，能看到崩溃堆栈。")
    C.info("设备：%s" % dev)
    C.info("本 App 包名：%s" % pkg)
    C.hr()

    mode = C.choose(
        "看哪一种",
        [
            "本 App 的（按包名过滤，最干净）",
            "只看崩溃（Fatal / AndroidRuntime / DEBUG）",
            "全部（很吵，但什么都有）",
        ],
        default=1,
    )

    base = [adb, "-s", dev, "logcat", "-v", "time"]
    keep = None

    if mode == 1:
        # 先试着拿 pid，拿到就能用 --pid（最准）
        pid = ""
        try:
            r = subprocess.run([adb, "-s", dev, "shell", "pidof", pkg],
                               capture_output=True, text=True, timeout=10)
            pid = (r.stdout or "").strip().split()[0] if r.stdout.strip() else ""
        except Exception:
            pid = ""

        if pid:
            C.ok("App 正在运行，pid=%s，只收它的日志" % pid)
            base = base + ["--pid=%s" % pid]
        else:
            C.warn("App 没在运行（或拿不到 pid），改成按包名关键字过滤。")
            C.info("建议先在手机上把 App 打开，再看这里。")
            keep = re.compile(re.escape(pkg), re.I)

    elif mode == 2:
        base = base + ["*:F", "AndroidRuntime:E", "DEBUG:E"]

    C.hr()
    C.info("按 Ctrl+C 退出。")
    C.info("")
    stream(adb, dev, base, keep)
    return 0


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

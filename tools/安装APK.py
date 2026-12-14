#!/usr/bin/env python3
"""装 APK 到手机。就一个流程，不绕弯。

    1. 运行本脚本
    2. 把 apk 拖进这个黑窗口（会粘出路径）
    3. 按回车

然后就去装。装完自动关窗口。

也能直接把 apk 拖到本文件图标上（Windows 会把路径当参数传进来），
效果一样，省一步。

装失败会直接告诉你原因和怎么办：
    INSTALL_FAILED_UPDATE_INCOMPATIBLE  签名不一致 → 问你卸不卸载
    INSTALL_FAILED_VERSION_DOWNGRADE    版本比手机低 → 说明原因
    INSTALL_FAILED_INSUFFICIENT_STORAGE 空间不够
    INSTALL_PARSE_FAILED                包本身坏了
"""
from __future__ import annotations

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402


def ask_apk() -> str | None:
    """要一个 apk 路径。支持拖进来（会带引号）或手动输入。"""
    C.info("把 apk 拖进这个窗口，然后按回车：")
    C.info("（也可以直接输入路径，或按 Ctrl+C 退出）")

    for _try in range(3):
        print()
        try:
            raw = input("  apk > ").strip()
        except (EOFError, KeyboardInterrupt):
            print()
            return None

        if not raw:
            C.warn("没输入内容。再拖一次。")
            continue

        # 拖进来的路径通常带引号，处理掉。
        # 有些终端会在末尾多给一个 & （cmd 的后台符号），先剔掉。
        path = raw.strip()
        if path.endswith("&"):
            path = path[:-1].strip()
        path = path.strip().strip('"').strip("'").strip()
        path = os.path.expanduser(path)

        if not os.path.isabs(path):
            path = os.path.abspath(path)

        if not os.path.isfile(path):
            C.warn("找不到这个文件：%s" % path)
            C.info("再拖一次试试。")
            continue

        if not path.lower().endswith(".apk"):
            C.warn("这个不是 .apk 文件：%s" % os.path.basename(path))
            if not C.confirm("还是要装它？", default_no=True):
                continue

        return path

    return None


def explain_failure(out: str, adb: str, apk: str) -> None:
    """把 adb 的报错翻译成"怎么办"。"""
    if "INSTALL_FAILED_UPDATE_INCOMPATIBLE" in out:
        C.hr()
        C.err("签名不一致 —— 装不上")
        C.info("新包和老包不是同一个证书签的，跟版本号无关。")
        C.info("")
        pkg = C.apk_package(apk)
        if pkg:
            C.info("包名：%s" % pkg)
        C.info("")
        C.info("只能先卸一次，之后就不会再冲突。")
        C.info("卸载会清空这个 App 的数据。")
        C.hr()

        if not pkg:
            C.warn("没解析出包名，得你自己在手机上卸载。")
            return

        if not C.confirm("现在卸载再装？", default_no=True):
            C.info("好，什么都没动。")
            return

        import subprocess
        C.info("正在卸载 %s ..." % pkg)
        subprocess.run([adb, "uninstall", pkg],
                       capture_output=True, text=True, timeout=120)
        C.info("正在安装 ...")
        okk, out2 = C.adb_install(adb, apk)
        print()
        for line in out2.strip().splitlines():
            C.info(line)
        if okk:
            C.ok("装好了（App 数据已清空）。")
        else:
            C.err("还是没成，把上面那几行发我。")
        return

    if "INSTALL_FAILED_VERSION_DOWNGRADE" in out:
        C.hr()
        C.err("版本比手机上的低 —— Android 不让降级")
        C.info("两个办法：")
        C.info("1) 手机上先卸载，再装")
        C.info("2) 等一个构建号更大的包")
        C.hr()
        return

    if "INSTALL_FAILED_INSUFFICIENT_STORAGE" in out:
        C.err("手机空间不够，清一点再试。")
        return

    if "INSTALL_PARSE_FAILED" in out:
        C.err("这个 apk 文件本身有问题（下坏了 / 不是真 apk）。")
        C.info("重新下载一次。")
        return

    if "INSTALL_FAILED_ABORTED" in out:
        C.err("手机端取消了安装。")
        C.info("看手机屏幕，是不是弹了确认框你没点。")
        return

    C.err("没装成功。上面是 adb 的原文。")
    C.info("把那段发我，我能看明白。")


def main() -> int:
    # 参数里已经有 apk（拖到图标上的情况），直接用
    apk = C.find_apk_arg()
    if apk:
        C.ok("要装：%s" % apk)
    else:
        C.title("装 APK")
        apk = ask_apk()
        if not apk:
            C.warn("没拿到 apk，退出。")
            return 1

    # 检查文件
    size_mb = os.path.getsize(apk) / 1048576
    print()
    C.info("文件：%s" % os.path.basename(apk))
    C.info("大小：%.2f MB" % size_mb)
    pkg = C.apk_package(apk)
    if pkg:
        C.info("包名：%s" % pkg)

    # 找 adb
    adb = C.find_adb()
    if not adb:
        print()
        C.err("找不到 adb。先运行「装adb.py」。")
        return 1

    # 找手机
    dev = C.require_device(adb)
    if not dev:
        return 1
    C.info("手机：%s" % dev)
    C.hr()

    # 装
    C.info("正在安装 ...")
    print()
    okk, out = C.adb_install(adb, apk)
    for line in out.strip().splitlines():
        C.info(line)

    if okk:
        print()
        C.ok("装好了。")
        return 0

    print()
    explain_failure(out, adb, apk)
    return 1


if __name__ == "__main__":
    code = 1
    try:
        code = main()
    except KeyboardInterrupt:
        print()
        C.info("已取消")
    except Exception as e:
        C.err("出错了：%s" % e)
        import traceback
        traceback.print_exc()

    # 成功就 3 秒后自动关，失败就停住让你看清楚
    if code == 0:
        import time
        print()
        for i in (3, 2, 1):
            print("\r  %d 秒后自动关闭 ..." % i, end="", flush=True)
            time.sleep(1)
        print("\r" + " " * 30)
    else:
        _console.pause()
    sys.exit(code)

#!/usr/bin/env python3
"""装 / 修 adb（Android platform-tools）。

用法
----
    右键运行即可，全自动。

它做什么
--------
1. 先找找是不是已经装了（多个常见位置都查）
2. 装了就报一下版本，直接用
3. 没装就下载官方 zip 解到 E:\\tools\\platform-tools，再验证

为什么值得单独一个脚本
--------------------
"这个程序能用、另一个一开就崩" 十有八九是电脑上装了好几份不同版本的
adb.exe，都抢 5037 端口，先起的赢了，后来的发命令就被拒。
统一到一份、路径明确，这类怪事就没了。
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402

DEST = r"E:\tools"


def download(url: str, dest: str) -> bool:
    """下载，尽量带重试。"""
    import urllib.request

    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    for i in range(3):
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                total = int(r.headers.get("Content-Length") or 0)
                got = 0
                with open(dest, "wb") as f:
                    while True:
                        chunk = r.read(65536)
                        if not chunk:
                            break
                        f.write(chunk)
                        got += len(chunk)
                        if total:
                            pct = got * 100 // total
                            print("\r  下载中 %d%% (%.1f/%.1f MB)" % (
                                pct, got / 1048576, total / 1048576),
                                end="", flush=True)
            print()
            return True
        except Exception as e:
            print()
            C.warn("第 %d 次下载失败：%s" % (i + 1, e))
    return False


def main() -> int:
    C.title("adb（Android platform-tools）")

    existing = C.find_adb()
    if existing:
        C.ok("已经装好了：%s" % existing)
        C.info(C.adb_version(existing))
        C.hr()

        # 顺手检查有没有别的 adb 在抢端口
        others = []
        for p in [
            r"E:\tools\platform-tools\adb.exe",
            r"C:\platform-tools\adb.exe",
            os.path.join(os.environ.get("LOCALAPPDATA", ""), "Android", "Sdk",
                         "platform-tools", "adb.exe"),
        ]:
            if os.path.isfile(p) and os.path.normcase(p) != os.path.normcase(existing):
                others.append(p)
        on_path = shutil.which("adb")
        if on_path and os.path.normcase(on_path) != os.path.normcase(existing):
            others.append(on_path)

        if others:
            C.warn("注意：电脑上还有别的 adb，可能抢 5037 端口导致时好时坏：")
            for o in others:
                C.info("  " + o)
            C.info("")
            C.info("建议统一用上面那个。把多余的删掉或改名即可。")
        else:
            C.ok("没有发现多余的 adb，环境是干净的。")
        return 0

    C.warn("没找到 adb，开始下载安装 ...")
    C.info("下载地址：%s" % C.ADB_URL)

    os.makedirs(DEST, exist_ok=True)
    tmp = os.path.join(os.environ.get("TEMP", "."), "platform-tools.zip")

    if not download(C.ADB_URL, tmp):
        C.hr()
        C.err("下载失败（国内访问 Google 有时会断）。三个办法：")
        C.info("1) 挂个能上 Google 的网络再运行一次")
        C.info("2) 浏览器手动下载下面这个链接，")
        C.info("   解压后把 platform-tools 文件夹放到 E:\\tools\\ 下：")
        C.info("   " + C.ADB_URL)
        C.info("3) 用 Android Studio 自带的：")
        C.info("   %LOCALAPPDATA%\\Android\\Sdk\\platform-tools\\adb.exe")
        return 1

    C.info("解压到 %s ..." % DEST)
    try:
        with zipfile.ZipFile(tmp) as z:
            z.extractall(DEST)
    except Exception as e:
        C.err("解压失败：%s" % e)
        return 1

    adb = os.path.join(DEST, "platform-tools", "adb.exe")
    if not os.path.isfile(adb):
        C.err("解压后没找到 adb.exe，压缩包结构可能变了。")
        return 1

    C.ok("装好了：%s" % adb)
    C.info(C.adb_version(adb))

    C.hr()
    C.info("验证一下能不能看到手机：")
    try:
        r = subprocess.run([adb, "start-server"], capture_output=True,
                           text=True, timeout=30)
        r = subprocess.run([adb, "devices"], capture_output=True, text=True,
                           timeout=20)
        for line in (r.stdout or "").strip().splitlines():
            C.info("  " + line)
        devs = C.list_devices(adb)
        if devs:
            C.ok("看到 %d 台设备，可以用了。" % len(devs))
        else:
            C.warn("还没看到手机。插上数据线，手机上允许 USB 调试。")
    except Exception as e:
        C.warn("验证时出错：%s" % e)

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

#!/usr/bin/env python3
"""装 APK 到手机。就一个流程，不绕弯。

    1. 运行本脚本
    2. 把 apk 或压缩包（.zip）拖进这个黑窗口（会粘出路径）
    3. 按回车

装完窗口**不会自动关**：
    - 按回车接着装下一个（把新的 apk / 压缩包拖进来再回车）
    - 输入 q 或按 Ctrl+C 退出

也能直接把 apk / 压缩包拖到本文件图标上（Windows 会把路径当参数传进来），
效果一样，省一步；装完后同样停在这里等你继续装下一个。

支持两种输入：
    - 单独的 .apk 文件（手动解压后的，或云编译下载的）
    - .zip 压缩包：自动在包里找 .apk，解到临时目录再装；包里有多个 apk 时让你选

装失败会直接告诉你原因和怎么办：
    INSTALL_FAILED_UPDATE_INCOMPATIBLE  签名不一致 → 问你卸不卸载
    INSTALL_FAILED_VERSION_DOWNGRADE    版本比手机低 → 说明原因
    INSTALL_FAILED_INSUFFICIENT_STORAGE 空间不够
    INSTALL_PARSE_FAILED                包本身坏了
"""
from __future__ import annotations

import os
import shutil
import sys
import tempfile
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402


# ─────────────────────────── 输入识别（apk / 压缩包） ───────────────────────────

def _zip_entry_name(info: zipfile.ZipInfo) -> str:
    """zip 里没打 UTF-8 标记的文件名，Windows 中文系统下多半是 GBK。"""
    name = info.filename
    if not (info.flag_bits & 0x800):
        try:
            name = name.encode("cp437").decode("gbk")
        except Exception:
            pass
    return name.replace("\\", "/")


def _pick_apk(cands: list[tuple[object, str]], where: str) -> tuple[object, str]:
    """cands = [(info或路径, 显示名)]。多个时让用户挑。"""
    if len(cands) == 1:
        return cands[0]
    print()
    C.info("%s里有 %d 个 apk：" % (where, len(cands)))
    opts = []
    for item, name in cands:
        if isinstance(item, zipfile.ZipInfo):
            size = item.file_size
        else:
            size = os.path.getsize(item)
        opts.append("%s  (%.2f MB)" % (name, size / 1048576))
    idx = C.choose("要装哪一个", opts, 1)
    return cands[idx - 1]


def extract_apk_from_zip(zip_path: str) -> tuple[str | None, str | None]:
    """从 zip 里找出 apk，解到临时目录。返回 (apk路径, 临时目录)。"""
    if not zipfile.is_zipfile(zip_path):
        C.err("这个文件打不开，不是有效的 zip 压缩包：%s" % os.path.basename(zip_path))
        return None, None

    try:
        with zipfile.ZipFile(zip_path) as z:
            cands: list[tuple[zipfile.ZipInfo, str]] = []
            names: list[str] = []
            for info in z.infolist():
                name = _zip_entry_name(info)
                if info.is_dir():
                    continue
                names.append(name)
                if name.lower().endswith(".apk") and info.file_size > 0:
                    cands.append((info, name))

            if not cands:
                C.err("压缩包里没有找到 .apk 文件。")
                for n in names[:10]:
                    C.info("  包内：%s" % n)
                if len(names) > 10:
                    C.info("  ...（还有 %d 个文件）" % (len(names) - 10))
                return None, None

            info, name = _pick_apk(cands, "压缩包")
            tempdir = tempfile.mkdtemp(prefix="lhk_apk_")
            base = os.path.basename(name) or "app.apk"
            out = os.path.join(tempdir, base)
            with z.open(info) as src, open(out, "wb") as dst:
                shutil.copyfileobj(src, dst)

        if not os.path.isfile(out) or os.path.getsize(out) == 0:
            shutil.rmtree(tempdir, ignore_errors=True)
            C.err("从压缩包里解出来的 apk 是空的，包可能坏了。")
            return None, None
        C.ok("已从压缩包里取出：%s" % base)
        return out, tempdir
    except zipfile.BadZipFile:
        C.err("压缩包损坏或格式不支持：%s" % os.path.basename(zip_path))
        return None, None


def find_apks_in_dir(folder: str) -> list[str]:
    """在文件夹里找 apk（含子目录）。"""
    found: list[str] = []
    for root, _dirs, files in os.walk(folder):
        for f in files:
            if f.lower().endswith(".apk"):
                found.append(os.path.join(root, f))
    return found


def resolve_input(path: str) -> tuple[str | None, str | None]:
    """把用户给的路径解析成要装的 apk 路径。

    返回 (apk路径, 临时目录或None)。临时目录用完要删。
    """
    low = path.lower()

    if os.path.isdir(path):
        apks = find_apks_in_dir(path)
        if not apks:
            C.err("这个文件夹里没有 .apk 文件：%s" % path)
            return None, None
        pick = _pick_apk([(p, os.path.relpath(p, path)) for p in apks], "文件夹")
        return pick[0], None

    if not os.path.isfile(path):
        C.err("找不到这个文件：%s" % path)
        return None, None

    if low.endswith(".apk"):
        return path, None

    if low.endswith(".zip"):
        return extract_apk_from_zip(path)

    C.err("只认 .apk 文件和 .zip 压缩包：%s" % os.path.basename(path))
    C.info("如果压缩包是 .7z / .rar，先在电脑上右键解压，再把里面的 apk 拖进来。")
    return None, None


def find_input_arg() -> str | None:
    """从拖到图标/命令行参数里挑出 apk、zip 或文件夹。"""
    for a in C.drop_args():
        low = a.lower()
        if not os.path.exists(a):
            continue
        if low.endswith(".apk") or low.endswith(".zip") or os.path.isdir(a):
            return a
    return None


def ask_input() -> str | None:
    """要一个 apk / 压缩包路径。支持拖进来（会带引号）或手动输入。"""
    C.info("把 apk 或压缩包（zip）拖进这个窗口，然后按回车：")
    C.info("（也可以直接输入路径，或按 Ctrl+C 退出）")

    for _try in range(3):
        print()
        try:
            raw = input("  apk/zip > ").strip()
        except (EOFError, KeyboardInterrupt):
            print()
            return None

        if not raw:
            C.warn("没输入内容。再拖一次。")
            continue

        if raw.lower() in ("q", "quit", "exit"):
            return None

        # 拖进来的路径通常带引号，处理掉。
        # 有些终端会在末尾多给一个 & （cmd 的后台符号），先剔掉。
        path = raw.strip()
        if path.endswith("&"):
            path = path[:-1].strip()
        path = path.strip().strip('"').strip("'").strip()
        path = os.path.expanduser(path)

        if not os.path.isabs(path):
            path = os.path.abspath(path)

        if not os.path.exists(path):
            C.warn("找不到这个文件：%s" % path)
            C.info("再拖一次试试。")
            continue

        low = path.lower()
        if not (os.path.isdir(path) or low.endswith(".apk") or low.endswith(".zip")):
            C.warn("这个不是 .apk 或 .zip：%s" % os.path.basename(path))
            if not C.confirm("还是要试试？", default_no=True):
                continue

        return path

    return None


# ─────────────────────────── 装失败的解释 ───────────────────────────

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


# ──────────────────────────────── 主流程 ────────────────────────────────

def install_once(src: str) -> bool:
    """处理一个输入（apk / zip / 文件夹）并安装。返回是否装成功。"""
    tempdir = None
    try:
        apk, tempdir = resolve_input(src)
        if not apk:
            return False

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
            return False

        # 找手机
        dev = C.require_device(adb)
        if not dev:
            return False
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
            return True

        print()
        explain_failure(out, adb, apk)
        return False
    finally:
        if tempdir:
            shutil.rmtree(tempdir, ignore_errors=True)


def _wait_enter_or_quit() -> bool:
    """等按回车继续；输入 q 返回 False 退出。"""
    print()
    try:
        got = input("  按回车继续装下一个（输入 q 退出）: ").strip().lower()
    except (EOFError, KeyboardInterrupt):
        print()
        return False
    return got not in ("q", "quit", "exit", "n", "no")


def main() -> int:
    # 拖到图标上启动时，参数里已经带了第一个文件
    pending = find_input_arg()
    first = True

    while True:
        if pending:
            src, pending = pending, None
            print()
            C.ok("要装：%s" % src)
        else:
            if not first:
                # 一次装完不关窗口，按回车接着装下一个
                if not _wait_enter_or_quit():
                    C.info("已退出。")
                    return 0
            C.title("装 APK")
            src = ask_input()
            if not src:
                C.info("已退出。")
                return 0
        first = False

        try:
            install_once(src)
        except KeyboardInterrupt:
            print()
            C.info("已取消本次安装。")
            continue
        except Exception as e:
            C.err("出错了：%s" % e)
            import traceback
            traceback.print_exc()
            print()
            C.info("这个文件没装成，换下一个试试。")


if __name__ == "__main__":
    code = 0
    try:
        code = main()
    except KeyboardInterrupt:
        print()
        C.info("已退出")
    except Exception as e:
        C.err("出错了：%s" % e)
        import traceback
        traceback.print_exc()
        _console.pause()
        code = 1
    sys.exit(code)

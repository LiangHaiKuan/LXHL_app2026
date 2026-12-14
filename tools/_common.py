#!/usr/bin/env python3
"""tools/ 下所有脚本共用的东西：路径、找 adb、找设备、跑命令、菜单。

为什么所有脚本都 import 它
--------------------------
以前每个 bat 各自抄一遍"在哪找 adb""怎么判断手机连上没"，
结果一处改了别处忘，还经常出现"这个脚本能用那个不能用"。
集中到这一个文件之后，修一次全好。
"""
from __future__ import annotations

import io
import json
import os
import re
import shutil
import subprocess
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
LOGS = os.path.join(HERE, "logs")
IDENTITY = os.path.join(ROOT, "app_identity.json")
PUBSPEC = os.path.join(ROOT, "pubspec.yaml")
WORKFLOW = os.path.join(ROOT, ".github", "workflows", "build-apk.yml")
CONFIG = os.path.join(HERE, "config.json")

ADB_URL = "https://dl.google.com/android/repository/platform-tools-latest-windows.zip"


# ────────────────────────────── 配置 ──────────────────────────────

_CFG_CACHE: dict | None = None


def cfg(key: str, default=None):
    """读 tools/config.json 里的一项。

    为什么要这个文件
    ---------------
    以前 adb 路径、GitHub 仓库名、端口都写死在代码里。换电脑、换网段、
    换仓库就得改代码，很容易漏。现在全部收到 config.json，改配置不改代码。

    文件不存在、或者某一项没填，就返回 default（代码里的合理兜底）。
    所以删掉这个文件也能跑，只是回到"默认行为"。
    """
    global _CFG_CACHE
    if _CFG_CACHE is None:
        try:
            with io.open(CONFIG, encoding="utf-8") as f:
                _CFG_CACHE = json.load(f)
        except Exception:
            _CFG_CACHE = {}
    v = _CFG_CACHE.get(key)
    return default if v in (None, "") else v


def config_path() -> str:
    return CONFIG


# ────────────────────────────── 输出 ──────────────────────────────

_W = 62


def title(text: str) -> None:
    print()
    print(" " + "=" * _W)
    print("   " + text)
    print(" " + "=" * _W)
    print()


def info(text: str) -> None:
    print("  " + text)


def ok(text: str) -> None:
    print("  " + text)


def warn(text: str) -> None:
    print("  " + text)


def err(text: str) -> None:
    print("  " + text)


def hr() -> None:
    print("  " + "-" * _W)


# ────────────────────────────── 项目信息 ──────────────────────────────

def _repo_name() -> str:
    """pubspec.yaml 的 name（各分支不同：hello_demo / bletool / sn_burn …）。"""
    try:
        for line in io.open(PUBSPEC, encoding="utf-8"):
            if line.startswith("name:"):
                return line.split(":", 1)[1].strip().strip("\"'")
    except Exception:
        pass
    return "app"


def _repo_org() -> str:
    """CI 里 flutter create --org 的取值（各分支 workflow 都写着）。"""
    try:
        text = io.open(WORKFLOW, encoding="utf-8").read()
        m = re.search(r"--org\s+([\w.]+)", text)
        if m:
            return m.group(1)
    except Exception:
        pass
    return "com.lhk"


def _repo_label() -> str:
    """手机桌面显示名，依次找：仓库里真有的 android 工程 → ci 里的 manifest → workflow 的 sed。"""
    for rel in (os.path.join("android", "app", "src", "main", "AndroidManifest.xml"),
                os.path.join("ci", "AndroidManifest.xml")):
        path = os.path.join(ROOT, rel)
        if not os.path.isfile(path):
            continue
        try:
            m = re.search(r'android:label="([^"]+)"', io.open(path, encoding="utf-8").read())
            if m:
                return m.group(1).strip()
        except Exception:
            pass
    try:
        found = re.findall(r'android:label="([^"]*)"',
                           io.open(WORKFLOW, encoding="utf-8").read())
        if found:
            return found[-1].strip()
    except Exception:
        pass
    return ""


def load_identity() -> dict:
    """App 身份：app_identity.json 优先，没有就从仓库自身推出来。

    为什么不再写死「调试基座」
    --------------------------
    tools/ 是**全仓库通用**的，会同步到每一条分支。写死一个名字，
    换到别的分支就报错应用名，排查「装的到底是哪个 App」时反而误导。
    现在按 分支自己的 pubspec / manifest / workflow 推，放哪都对。
    """
    if os.path.isfile(IDENTITY):
        try:
            with io.open(IDENTITY, encoding="utf-8") as f:
                data = json.load(f)
            if data.get("name"):
                return data
        except Exception:
            pass
    name = _repo_name()
    return {
        "name": _repo_label() or name,
        "package": name,
        "org": _repo_org(),
    }


def read_version() -> tuple[str, str]:
    """从 pubspec.yaml 读 (版本, 构建号)。"""
    version, build = "0.0.0", "0"
    try:
        for line in io.open(PUBSPEC, encoding="utf-8"):
            if line.startswith("version:"):
                raw = line.split(":", 1)[1].strip()
                if "+" in raw:
                    version, build = raw.split("+", 1)
                else:
                    version = raw
                break
    except Exception:
        pass
    return version, build


def app_label() -> str:
    """桌面显示名，找不到就用 pubspec name。"""
    return (load_identity().get("name") or _repo_name()).strip()


def app_package() -> str:
    """applicationId（装包、强杀、看内存都要用它）。

    仓库里带 android 工程（如批量OTA）就直接读 gradle；
    其余分支的 android/ 是 CI 现场生成的、不在仓库里，只能用 org + pubspec name 拼
    （各分支 workflow 正是 `flutter create --org com.lhk --project-name <name>`，
    拼出来就是真实的 applicationId）。
    """
    for rel in ("android/app/build.gradle.kts", "android/app/build.gradle"):
        path = os.path.join(ROOT, rel)
        if not os.path.isfile(path):
            continue
        try:
            m = re.search(r'applicationId\s*=?\s*"([\w.]+)"',
                          io.open(path, encoding="utf-8").read())
            if m:
                return m.group(1)
        except Exception:
            pass
    ident = load_identity()
    return "%s.%s" % (ident.get("org", "com.lhk"), ident.get("package", _repo_name()))


# ────────────────────────────── adb ──────────────────────────────

def find_adb() -> str | None:
    """按优先级找 adb.exe。找到返回路径，找不到返回 None。

    查找顺序（前面的优先）：
      1. tools/config.json 里的 adb_path（你手动指定的，绝对优先）
      2. 环境变量 ADB / ADB_EXE
      3. 常见安装位置（E:\\tools、C:\\platform-tools、Android SDK）
      4. PATH 里的 adb
      5. config.json 里的 android_tools_dir + platform-tools\\adb.exe

    换电脑、换安装位置时，**只改 config.json 一行**，不用动代码。
    """
    cands = []

    # 1) 配置文件指定（最高优先级）
    conf_adb = cfg("adb_path")
    if conf_adb:
        cands.append(os.path.expanduser(str(conf_adb)))

    # 2) 环境变量
    env = os.environ.get("ADB") or os.environ.get("ADB_EXE")
    if env:
        cands.append(env)

    # 3) 常见安装位置
    tools_dir = cfg("android_tools_dir", r"E:\tools")
    cands += [
        os.path.join(str(tools_dir), "platform-tools", "adb.exe"),
        r"C:\platform-tools\adb.exe",
        r"D:\platform-tools\adb.exe",
        os.path.join(os.environ.get("LOCALAPPDATA", ""), "Android", "Sdk",
                     "platform-tools", "adb.exe"),
        os.path.join(os.environ.get("USERPROFILE", ""), "AppData", "Local",
                     "Android", "Sdk", "platform-tools", "adb.exe"),
    ]

    for c in cands:
        if c and os.path.isfile(c):
            return c

    # 4) PATH
    on_path = shutil.which("adb")
    if on_path:
        return on_path
    return None


def adb_version(adb: str) -> str:
    try:
        r = subprocess.run([adb, "version"], capture_output=True, text=True,
                           timeout=15)
        lines = [l.strip() for l in r.stdout.splitlines() if l.strip()]
        return " ".join(lines[:1]) or "未知"
    except Exception:
        return "未知"


def list_devices(adb: str) -> list[str]:
    """返回处于 device 状态的序列号列表。"""
    try:
        r = subprocess.run([adb, "devices"], capture_output=True, text=True,
                           timeout=20)
    except Exception:
        return []
    out = []
    for line in r.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "device":
            out.append(parts[0])
    return out


def list_unauthorized(adb: str) -> list[str]:
    """返回没授权（手机没点允许）的设备。"""
    try:
        r = subprocess.run([adb, "devices"], capture_output=True, text=True,
                           timeout=20)
    except Exception:
        return []
    out = []
    for line in r.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "unauthorized":
            out.append(parts[0])
    return out


def require_device(adb: str) -> str | None:
    """确保有可用设备；没有就打印原因并返回 None。"""
    if not adb:
        err("找不到 adb。先运行「装adb.py」。")
        return None

    try:
        subprocess.run([adb, "start-server"], capture_output=True, timeout=30)
    except Exception:
        pass

    devs = list_devices(adb)
    if devs:
        return devs[0]

    unauth = list_unauthorized(adb)
    if unauth:
        err("手机连上了，但还没授权。")
        info("看一眼手机屏幕，点「允许 USB 调试」，然后重跑。")
        return None

    err("没找到手机。检查这四条：")
    info("1) 数据线是不是只能充电的（换一根试试）")
    info("2) 手机「开发者选项 - USB 调试」打开了吗")
    info("3) 手机弹的「允许 USB 调试」点允许了吗")
    info("4) 手机和电脑之间是不是走 USB  hub（直插主板更稳）")
    return None


def adb_install(adb: str, apk: str, allow_downgrade: bool = False) -> tuple[bool, str]:
    """安装 APK。返回 (成功?, 输出文本)。"""
    cmd = [adb, "install", "-r"]
    if allow_downgrade:
        cmd.append("-d")
    cmd.append(apk)
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=600)
        out = (r.stdout or "") + (r.stderr or "")
        return r.returncode == 0, out
    except subprocess.TimeoutExpired:
        return False, "安装超时（10 分钟）"
    except Exception as e:
        return False, str(e)


# ────────────────────────────── APK 包名 ──────────────────────────────

def apk_package(apk: str) -> str | None:
    """从 APK 的 AndroidManifest.xml 里解出包名。

    AndroidManifest 是二进制 AXML，但包名一定在字符串池里，
    且是"像包名、又不是库包名、不是类名"的那个。
    """
    try:
        with zipfile.ZipFile(apk) as z:
            raw = z.read("AndroidManifest.xml")
    except Exception:
        return None

    pool = _string_pool(raw)
    if not pool:
        return None

    lib_prefixes = (
        "android.", "androidx.", "com.google.", "com.android.",
        "kotlin.", "kotlinx.", "java.", "javax.", "org.jetbrains.",
        "dalvik.", "ch.qos.", "io.flutter.", "com.facebook.",
    )
    pat = re.compile(r"^[a-zA-Z][a-zA-Z0-9_]*(?:\.[a-zA-Z][a-zA-Z0-9_]*){1,5}$")

    cands = []
    for s in pool:
        if not pat.match(s):
            continue
        low = s.lower()
        if any(low.startswith(p) for p in lib_prefixes):
            continue
        if s.rsplit(".", 1)[-1][:1].isupper():   # 类名
            continue
        if s not in cands:
            cands.append(s)

    if not cands:
        return None

    cands.sort(key=lambda s: (s.count("."), len(s)))
    return cands[0]


def _string_pool(raw: bytes) -> list[str]:
    """解析 AXML 的字符串池（chunk type 0x0001）。"""
    import struct

    if len(raw) < 8:
        return []
    off = 8
    while off + 8 <= len(raw):
        try:
            ctype, header_size, chunk_size = struct.unpack_from("<HHI", raw, off)
        except struct.error:
            return []
        if chunk_size == 0 or off + chunk_size > len(raw):
            return []
        if ctype == 0x0001:
            return _parse_pool(raw, off, header_size)
        off += chunk_size
    return []


def _parse_pool(raw: bytes, base: int, header_size: int) -> list[str]:
    import struct

    try:
        string_count, _sc, flags, strings_start, _st = struct.unpack_from(
            "<IIIII", raw, base + 8)
    except struct.error:
        return []

    utf8 = bool(flags & (1 << 8))
    offsets = []
    for i in range(min(string_count, 20000)):
        try:
            (o,) = struct.unpack_from("<I", raw, base + header_size + i * 4)
            offsets.append(o)
        except struct.error:
            break

    data_base = base + strings_start
    out = []
    for o in offsets:
        p = data_base + o
        try:
            if utf8:
                def varint(pp):
                    v = shift = 0
                    while True:
                        b = raw[pp]
                        v |= (b & 0x7F) << shift
                        pp += 1
                        if not (b & 0x80):
                            return v, pp
                        shift += 7
                        if shift > 28:
                            return v, pp
                _, p = varint(p)
                blen, p = varint(p)
                s = raw[p:p + blen].decode("utf-8", "ignore")
            else:
                (slen,) = struct.unpack_from("<H", raw, p)
                p += 2
                s = raw[p:p + slen * 2].decode("utf-16-le", "ignore")
            out.append(s)
        except Exception:
            continue
    return out


# ────────────────────────────── 拖拽参数 ──────────────────────────────

def drop_args() -> list[str]:
    """取"拖进来的文件"。

    双击运行 → 空列表
    拖文件到脚本上 → 那些文件的绝对路径
    """
    args = []
    for a in sys.argv[1:]:
        if a.startswith("-"):
            continue
        args.append(os.path.abspath(a))
    return args


def find_apk_arg() -> str | None:
    """从拖进来的参数里挑出 apk 路径。"""
    for a in drop_args():
        if a.lower().endswith(".apk") and os.path.isfile(a):
            return a
    return None


def latest_download_apk() -> str | None:
    """找「下载」文件夹里最新的 apk。"""
    folder = os.path.join(os.environ.get("USERPROFILE", ""), "Downloads")
    if not os.path.isdir(folder):
        return None
    try:
        apks = [
            os.path.join(folder, f)
            for f in os.listdir(folder)
            if f.lower().endswith(".apk")
        ]
    except OSError:
        return None
    if not apks:
        return None
    apks.sort(key=lambda p: os.path.getmtime(p), reverse=True)
    return apks[0]


# ────────────────────────────── 菜单 ──────────────────────────────

def ask(prompt: str, default: str = "") -> str:
    """要一行输入；回车就用默认值。"""
    try:
        got = input("  " + prompt + ((" [" + default + "]") if default else "") + ": ")
    except (EOFError, KeyboardInterrupt):
        print()
        return default
    got = got.strip()
    return got or default


def confirm(prompt: str, default_no: bool = True) -> bool:
    """要一个 y/N。"""
    suffix = " (y/N)" if default_no else " (Y/n)"
    try:
        got = input("  " + prompt + suffix + ": ").strip().lower()
    except (EOFError, KeyboardInterrupt):
        print()
        return False
    if not got:
        return not default_no
    return got.startswith("y")


def choose(prompt: str, options: list[str], default: int = 1) -> int:
    """给个编号菜单，返回选中的序号（从 1 开始）。"""
    print()
    for i, opt in enumerate(options, 1):
        info("%d = %s" % (i, opt))
    got = ask(prompt, str(default))
    try:
        n = int(got)
    except ValueError:
        n = default
    if n < 1 or n > len(options):
        n = default
    return n

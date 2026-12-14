#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""logview.py —— 电脑端收手机日志。不需要 adb，不需要数据线，不需要知道手机 IP。

它做两件事：
  1. 监听 UDP 47821，等手机 App 广播「我在 192.168.x.x:端口」；
  2. 连上手机的 TCP 端口（47820 起），把日志实时打印到黑窗口，同时落盘。

落盘位置（**给 AI 读的就是这两个**）：
    tools/logs/latest.log        最新一份，永远是这个路径
    tools/logs/latest.meta.json  这一份是哪个设备、哪个版本、哪台手机
    tools/logs/<时间>.log        按 5 分钟切，只留最近 6 个（约 30 分钟）

常用：
    python tools/logview.py                    # 自动发现，一直收（日常就这个）
    python tools/logview.py 192.168.1.23       # 广播被拦时直接指定 IP
    python tools/logview.py --scan             # 扫整个网段找手机
    python tools/logview.py --all              # 同时收多台手机
    python tools/logview.py --once 20          # 收 20 秒就退出（给 AI 一次性取日志）
    python tools/logview.py --list             # 看已经存了哪些日志

Ctrl+C 退出。
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import re
import socket
import sys
import threading
import time

# ──────────────────────────── 控制台编码 ────────────────────────────
#
# 统一交给 _console 模块处理。它做两件事：
#   1. 把控制台代码页和 sys.stdout 编码**同时**切成 UTF-8（必须一起改，
#      只改一个必然乱码）
#   2. 把编不出来的字符降级成可读写法，绝不吐方框
#
# 为什么不在本文件里自己搞一遍：以前每个脚本各写一份，改一处忘三处。
# 现在只有 _console.py 一个地方管编码，所有脚本 import 它。
#
# 为什么这么做（踩坑记录）：
#   这台机器有全局环境变量 PYTHONUTF8=1 / PYTHONIOENCODING=utf-8，
#   而 cmd 代码页是 936。Python 按 UTF-8 写，cmd 按 GBK 解，满屏乱码。
#   从 bat 里 set PYTHONUTF8=0 只管那一个子进程，换个入口就绕过去。
#   _console.setup() 不看环境变量脸色，直接强制定死。

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console  # noqa: E402

_console.setup()

# 编不出目标编码时的替代写法（_console.safe 用的同一套）
_SAFE = _console.safe

BEACON_PORT = 47821
PORT_BASE = 47820
PORT_COUNT = 11
MAGIC = "LHKLOG1"

LINE_RE = re.compile(r"^(\d{2}:\d{2}:\d{2}\.\d{3}) ([VDIWEF])/(\S+) ?(.*)$")

# ──────────────────────── 日志级别 ────────────────────────
#
# 六级，和 Android logcat 对齐，从最啰嗦到最严重：
#   V verbose  逐帧/逐字节这种，平时不看
#   D debug    程序内部状态
#   I info     正常流程
#   W warn     还能跑但可能有问题
#   E error    这一步失败了
#   F fatal    整个 App 挂了
#
# 为什么要和 logcat 一致：一个人同时看 App 日志和 adb logcat 时，
# 不用记两套心智模型。而且 Flutter 社区、安卓原生文档都在用这套。

LEVEL_ORDER = "VDIWEF"
LEVEL_NAME = {
    "V": "verbose",
    "D": "debug",
    "I": "info",
    "W": "warn",
    "E": "error",
    "F": "fatal",
}

# --level 的具体值。空表示不过滤。
_LEVEL_MIN = ""

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_OUT = os.path.join(HERE, "logs")


# ──────────────────────────── 颜色 ────────────────────────────
#
# ANSI 颜色的开关（VT 处理）已经在 _console.setup() 里开了，
# 这里只留一个"要不要上色"的闸门。
# 判定：不是 TTY（被重定向到文件/管道）时不上色，
# 免得写进文件里一堆 [36m 这类转义码。


_COLOR = sys.stdout.isatty()


def c(code: str, s: str) -> str:
    return f"\033[{code}m{s}\033[0m" if _COLOR else s


def dim(s):    return c("90", s)
def red(s):    return c("91", s)
def yellow(s): return c("93", s)
def cyan(s):   return c("96", s)
def green(s):  return c("92", s)
def bold(s):   return c("1", s)


def _paint_for(letter: str):
    """按级别挑颜色。

    V 最淡（几乎不看），I 不加色（正常文本），W 黄，E 红，F 红底白字（最刺眼）。
    """
    return {
        "V": dim,
        "D": dim,
        "I": lambda s: s,
        "W": yellow,
        "E": red,
        "F": lambda s: c("97;41", s),   # 白字红底
    }.get(letter.upper(), lambda s: s)


def _passes_level(letter: str) -> bool:
    """--level 过滤：只保留"该级别及以上"的日志。"""
    if not _LEVEL_MIN:
        return True
    try:
        return LEVEL_ORDER.index(letter.upper()) >= LEVEL_ORDER.index(_LEVEL_MIN)
    except ValueError:
        return True   # 不认识的字母，宁可显示也不丢


def say(*parts) -> None:
    """打印一行。编不了的字符会被降级成可读形式，不会变成方框。"""
    _FOLLOW.emit(" ".join(_console.safe(p) for p in parts))


# ──────────────────────────── 滚动跟随 ────────────────────────────
#
# 要解决的问题
# ------------
# 日志一直在刷，你想往上翻看刚才那几行，结果一个刷新就把视图拽回底部，
# 根本没法看。控制台（Windows 尤其）没办法"只写进缓冲区不动视口"，
# 只要往屏幕上写新行，视口就跟着走。
#
# 办法
# ----
# 用一个"跟随开关"：
#   · 跟着（默认）  → 新日志立刻打出来，视口跟着走，看最新
#   · 停住          → 新日志只进队列，屏幕不动，你安心翻
#
# 怎么切换
#   · 按 N（或空格）：暂停 / 恢复
#   · 暂停时队列里攒了多少行，右下角会一直提示
#   · 按 B：回到"跟着"，并把攒下的补出来
#   · 按 Q：退出
#
# 为什么不用"检测你有没有往上滚"
#   Windows 控制台不暴露滚动位置，靠按键是唯一可靠的办法。
#   按一下 N 比"偷偷判断"清楚得多，你知道自己按了什么。


class _Follower:
    """控制台输出的跟随开关。线程安全。"""

    def __init__(self) -> None:
        self.follow = True
        self._pending: list[str] = []
        self._lock = threading.Lock()
        self._hint_shown = False

    def emit(self, line: str) -> None:
        """打一行（或攒起来）。"""
        with self._lock:
            if self.follow:
                self._write(line)
            else:
                self._pending.append(line)
                if len(self._pending) > 20000:
                    # 别让队列无限涨，只留最近的
                    self._pending = self._pending[-10000:]

    def pause(self) -> None:
        with self._lock:
            if not self.follow:
                return
            self.follow = False
            self._hint_shown = False
            self._write(yellow("⏸  已停住刷新 —— 你可以往上翻着看，屏幕不会动"))
            self._write(dim("    按 N 恢复跟随（会把攒下的补出来）　按 Q 退出"))

    def resume(self) -> None:
        with self._lock:
            if self.follow:
                return
            self.follow = True
            n = len(self._pending)
            self._write(
                green("▶  恢复跟随") +
                (dim("（补上攒下的 %d 行）" % n) if n else "")
            )
            if n:
                self._write(dim("─" * 66))
                for line in self._pending:
                    self._write(line)
                self._pending.clear()
                self._write(dim("─" * 66))

    def toggle(self) -> None:
        if self.follow:
            self.pause()
        else:
            self.resume()

    def clear_screen(self) -> None:
        """清屏。文件不受影响，只是屏幕干净了。"""
        with self._lock:
            if os.name == "nt":
                os.system("cls")
            else:
                print("\033[2J\033[H", end="", flush=True)
            self._write(dim("（屏幕已清空，日志文件不受影响）"))

    def pending_count(self) -> int:
        with self._lock:
            return len(self._pending)

    def _write(self, line: str) -> None:
        print(line, flush=True)


_FOLLOW = _Follower()


def _keyboard_listener() -> None:
    """后台读按键。只在真控制台下启用。

    按键：
        N / 空格   停住 / 恢复刷新
        B          回底部（恢复跟随，把攒下的补出来）
        C          清屏
        /          搜索（输入关键词回车，只显示匹配的行）
        Esc        清除搜索
        Q          退出
    """
    if not sys.stdin or not sys.stdin.isatty():
        return

    def handle(k: str) -> None:
        if k in ("n", " "):
            _FOLLOW.toggle()
        elif k == "b":
            _FOLLOW.resume()
        elif k == "c":
            _FOLLOW.clear_screen()
        elif k == "/":
            _prompt_search()
        elif k in ("\x1b", "s"):     # Esc 或 s：清掉搜索过滤
            _set_search("")
        elif k == "q":
            print()
            _FOLLOW._write(dim("收到 Q，退出。"))
            os._exit(0)

    def loop() -> None:
        try:
            if os.name == "nt":
                # Windows：msvcrt 逐键读，不占回车
                import msvcrt
                while True:
                    ch = msvcrt.getwch()
                    if ch == "\x00" or ch == "\xe0":
                        # 功能键/方向键，吞掉后半个字节
                        msvcrt.getwch()
                        continue
                    handle(ch.lower() if len(ch) == 1 else ch)
            else:
                # Linux / macOS
                import termios
                import tty
                fd = sys.stdin.fileno()
                old = termios.tcgetattr(fd)
                try:
                    tty.setcbreak(fd)
                    while True:
                        handle(sys.stdin.read(1).lower())
                finally:
                    termios.tcsetattr(fd, termios.TCSADRAIN, old)
        except Exception:
            # 读键失败不影响收日志，安静退化成"一直跟随"
            pass

    threading.Thread(target=loop, daemon=True, name="keys").start()


# ──────────────────────── 搜索 ────────────────────────
#
# 为什么要有：以前只能在里面翻眼睛找，几百行下去就找不着了。
# 现在按 / 输入关键词，屏幕只留匹配的行（用 --grep 也行，但那个要重启）。
#
# 和 --grep 的区别：--grep 是启动时定的，不能改；/ 是运行中随时能改。

_SEARCH = ""


def _set_search(kw: str) -> None:
    global _SEARCH
    _SEARCH = kw
    if kw:
        _FOLLOW._write(
            green("🔍 正在筛选：") + bold(kw) +
            dim("　（按 Esc 或 S 清除）")
        )
        _FOLLOW._write(
            dim("　　注意：只影响屏幕显示，文件里一直是完整日志")
        )
    else:
        _FOLLOW._write(dim("已清除搜索，恢复显示全部"))


def _prompt_search() -> None:
    """提示输入搜索词。输入期间暂停日志刷新，免得打岔。"""
    was_following = _FOLLOW.follow
    if was_following:
        _FOLLOW.pause()

    _FOLLOW._write(yellow("🔍 搜索（回车确认，直接回车=清除）："))
    try:
        kw = input("  关键词 > ").strip()
    except (EOFError, KeyboardInterrupt):
        kw = ""

    _set_search(kw)

    if was_following:
        _FOLLOW.resume()


def _matches(line: str) -> bool:
    """当前行是否符合搜索/--grep 条件。"""
    if _SEARCH:
        try:
            if not re.search(_SEARCH, line, re.I):
                return False
        except re.error:
            # 用户输入的不是合法正则，退回纯文本包含
            if _SEARCH.lower() not in line.lower():
                return False
    return True


def _status_ticker() -> None:
    """停住时，每秒更新一下"攒了多少行"。"""

    def loop() -> None:
        while True:
            time.sleep(1.0)
            n = _FOLLOW.pending_count()
            if n and not _FOLLOW.follow:
                # 用 \r 在最后一行原地刷新，不产生新的滚动
                print(
                    "\r  " + yellow("⏸ 已停住") + dim("　攒了 %d 行，按 N 补出来" % n)
                    + " " * 8,
                    end="", flush=True,
                )

    threading.Thread(target=loop, daemon=True, name="status").start()


def print_help(out_dir: str) -> None:
    """开屏说明。项目一多容易忘，所以每次运行都打一遍。"""
    box = "═" * 64
    print()
    print(dim(box))
    print(" " + bold("手机日志接收器") + dim("　　　用之前先看一遍，忘了就重跑"))
    print(dim(box))
    print()
    print(" " + cyan("① 手机和电脑连同一个 WiFi"))
    print("    " + dim("手机打开本 App，日志才会往外发"))
    print()
    print(" " + cyan("② 这个窗口会自动找手机，找到就开始滚日志"))
    print("    " + dim("找不到会提示；也可以 --ip 手机IP 直接连"))
    print()
    print(" " + cyan("③ 日志同时存成文件，AI 可以直接读："))
    print("    " + bold(os.path.join(out_dir, "latest.log")))
    print()
    print(dim("─" * 64))
    print(" " + bold("按键") + dim("（窗口里直接按，不用回车）"))
    print()
    print("   " + bold("N") + "      停住 / 恢复刷新")
    print("           " + dim("往上翻看旧日志时按一下，屏幕就不动了；"))
    print("           " + dim("再按一下恢复，会把攒下的按顺序补出来"))
    print()
    print("   " + bold("B") + "      回到底部（等同按 N 恢复）")
    print()
    print("   " + bold("C") + "      清屏（屏幕清空，文件不受影响）")
    print()
    print("   " + bold("/") + "      搜索关键词（回车确认，只显示匹配的行）")
    print("           " + dim("运行中随时能改；不影响文件，文件里一直是完整的"))
    print()
    print("   " + bold("Esc") + "    清除搜索（也可以按 S）")
    print()
    print("   " + bold("Q") + "      退出（也可以 Ctrl+C）")
    print()
    print(dim("─" * 64))
    print(" " + bold("日志级别") + dim("（前置字母，颜色不同）"))
    print()
    print("   " + dim("V") + "  最啰嗦   " + dim("") + "几乎不看，排查细节时才开")
    print("   " + cyan("D") + "  调试     " + dim("程序内部的中间状态"))
    print("   " + green("I") + "  普通     " + dim("正常流程：点了什么、走到哪一步"))
    print("   " + yellow("W") + "  警告     " + dim("还能跑，但可能有问题"))
    print("   " + red("E") + "  错误     " + dim("这一步失败了"))
    print("   " + red("F") + "  致命     " + dim("整个 App 挂了"))
    print()
    print("   手机端写日志：" + dim("L.d/L.v(细节)  L.i(正常)  L.w(警告)  L.e(错误)  L.f(致命)"))
    print()
    print(dim("─" * 64))
    print(" " + bold("命令行参数") + dim("（写在快捷方式里，或终端里跟）"))
    print()
    print("   " + dim("--once 20") + "      收 20 秒自动退出（AI 抓日志常用）")
    print("   " + dim("--grep ERROR") + "   只显示含 ERROR 的行")
    print("   " + dim("--level W") + "      只显示 W 及更严重的（W E F）")
    print("   " + dim("--tail 200") + "     只显示最近 200 行历史")
    print("   " + dim("--ip 192.168.1.5") + "  直接连这个 IP")
    print("   " + dim("--scan") + "        广播被拦时扫网段")
    print("   " + dim("--list") + "        看之前存过哪些日志")
    print("   " + dim("--no-color") + "   不要颜色（重定向到文件时用）")
    print()
    print(dim(box))
    print()


# ──────────────────────────── 落盘 ────────────────────────────

class Writer:
    """一份 latest.log + 按时间滚动的会话文件。线程安全。"""

    def __init__(self, folder: str, minutes: int = 5, keep: int = 6,
                 quiet: bool = False) -> None:
        self.folder = os.path.abspath(folder)
        self.minutes = minutes
        self.keep = keep
        self.quiet = quiet
        self.lock = threading.Lock()
        self._fh = None
        self._latest = None
        self._opened_at = 0.0
        self.latest_path = os.path.join(self.folder, "latest.log")
        self.meta_path = os.path.join(self.folder, "latest.meta.json")
        try:
            os.makedirs(self.folder, exist_ok=True)
        except OSError as e:
            say(red(f"建不了日志目录 {self.folder}：{e}"))

    def _prune(self) -> None:
        try:
            files = sorted(glob.glob(os.path.join(self.folder, "*.log")))
        except OSError:
            return
        for path in files[: max(0, len(files) - self.keep)]:
            if os.path.basename(path) == "latest.log":
                continue
            try:
                os.remove(path)
            except OSError:
                pass

    def _open(self) -> None:
        self.close()
        try:
            # latest.log 每次启动清空重写，保证 AI 读到的就是本次
            self._latest = open(self.latest_path, "w", encoding="utf-8")
        except OSError as e:
            say(red(f"写不了 {self.latest_path}：{e}"))
            self._latest = None
        name = time.strftime("%Y%m%d-%H%M%S.log")
        try:
            self._fh = open(os.path.join(self.folder, name), "a", encoding="utf-8")
            self._opened_at = time.time()
            self._prune()
        except OSError as e:
            say(red(f"写不了会话日志：{e}"))
            self._fh = None

    def header(self, lines: list[str]) -> None:
        with self.lock:
            if self._latest is None:
                self._open()
            for h in lines:
                self._raw(h)

    def _raw(self, line: str) -> None:
        for fh in (self._latest, self._fh):
            if fh is None:
                continue
            try:
                fh.write(line + "\n")
                fh.flush()
            except OSError:
                pass

    def write(self, line: str) -> None:
        with self.lock:
            if self._fh is None or time.time() - self._opened_at > self.minutes * 60:
                self._open()
            self._raw(line)

    def meta(self, data: dict) -> None:
        try:
            with open(self.meta_path, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)
        except OSError:
            pass

    def close(self) -> None:
        for attr in ("_fh", "_latest"):
            fh = getattr(self, attr)
            if fh is not None:
                try:
                    fh.close()
                finally:
                    setattr(self, attr, None)


# ──────────────────────────── 单台设备 ────────────────────────────

class Receiver:
    def __init__(self, args, writer: Writer) -> None:
        self.args = args
        self.writer = writer
        self.lock = threading.Lock()
        self.active: dict[tuple[str, int], str] = {}
        self.told: set[tuple[str, int]] = set()
        self.hist_shown = 0

    # ---------- 广播来的设备 ----------

    def on_beacon(self, info: dict, addr) -> None:
        ip = str(info.get("ip") or addr[0])
        port = int(info.get("port") or PORT_BASE)
        key = (ip, port)

        with self.lock:
            if key in self.active:
                return
            if not self.args.all and self.active:
                if key not in self.told:
                    self.told.add(key)
                    say(dim(f"（还发现一台 {ip}:{port}，想同时收多台加 --all）"))
                return
            self.active[key] = ""

        label = str(info.get("name") or ip)
        say()
        say(green("✔ 发现设备"), bold(label),
            dim(f"v{info.get('ver','?')} 构建{info.get('build','?')} 分支{info.get('branch','?')}"))
        say("   " + dim(f"{ip}:{port}   设备名 {info.get('dev','?')}"))
        threading.Thread(target=self.serve, args=(ip, port, info), daemon=True).start()

    # ---------- 连上去收 ----------

    def serve(self, ip: str, port: int, beacon: dict) -> None:
        key = (ip, port)
        label = str(beacon.get("name") or ip)
        try:
            say(green(f"→ 连接 {ip}:{port} …"))
            sock = socket.create_connection((ip, port), timeout=8)
            sock.settimeout(1.0)
            say(green("✔ 已连接") + dim("（先补发历史，然后实时）"))
        except OSError as e:
            say(red(f"连不上 {ip}:{port} → {e}"))
            with self.lock:
                self.active.pop(key, None)
            return

        buf = b""
        started = time.time()
        try:
            while True:
                if self.args.once and time.time() - started > self.args.once:
                    say(dim(f"（--once {self.args.once} 秒到，收工）"))
                    return
                try:
                    chunk = sock.recv(65536)
                except socket.timeout:
                    continue
                except OSError:
                    return
                if not chunk:
                    say(yellow("✖ 手机端断开（App 被杀 / 切后台 / 重启）"))
                    return
                buf += chunk
                while b"\n" in buf:
                    raw, buf = buf.split(b"\n", 1)
                    line = raw.decode("utf-8", "replace").rstrip("\r")
                    self.on_line(line, label, key, beacon)
        finally:
            try:
                sock.close()
            except OSError:
                pass
            with self.lock:
                self.active.pop(key, None)

    def on_line(self, line: str, label: str, key, beacon: dict) -> None:
        if not line:
            return

        if line.startswith("#HELLO "):
            try:
                info = json.loads(line[7:])
            except Exception:
                info = {}
            self.writer.header([
                f"# 设备 {info.get('name')} v{info.get('ver')} 构建{info.get('build')} "
                f"分支{info.get('branch')} 模式{info.get('mode')}",
                f"# 地址 {info.get('ip')}:{info.get('port')}  记录于 {time.strftime('%Y-%m-%d %H:%M:%S')}",
            ])
            self.writer.meta({
                "captured_at": time.strftime("%Y-%m-%d %H:%M:%S"),
                "device": info,
                "endpoint": f"{key[0]}:{key[1]}",
            })
            say(dim("─" * 66))
            return

        if line.startswith("#HIST "):
            n = line[6:].strip()
            try:
                self._hist_left = int(n)
            except ValueError:
                self._hist_left = 0
            if self.args.tail:
                say(dim(f"（历史 {n} 行，只显示最后 {self.args.tail} 行，文件里是全的）"))
            else:
                say(dim(f"（先补发最近 {n} 行历史）"))
            return

        if line.startswith("#PONG"):
            return

        self.writer.write(line)

        # 历史行按 --tail 截断（文件仍然写全）
        if self._hist_left > 0:
            self._hist_left -= 1
            if self.args.tail and self._hist_left >= self.args.tail:
                return

        if self.args.grep and not re.search(self.args.grep, line, re.I):
            return

        # 运行中按 / 输入的搜索词（不影响文件，只影响屏幕）
        if not _matches(line):
            return

        m = LINE_RE.match(line)
        if m:
            ts, lv, tag, msg = m.groups()

            # 级别过滤：--level W 表示只看 W 及更严重的
            if not _passes_level(lv):
                return

            paint = _paint_for(lv)
            prefix = f"{dim(label)} " if self.args.all else ""
            say(f"{prefix}{dim(ts)} {paint(lv)}/{cyan(tag.ljust(5))} {paint(msg)}")
        else:
            say(line)

    _hist_left = 0


# ──────────────────────────── 扫描网段 ────────────────────────────

def local_prefix() -> str | None:
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        parts = ip.split(".")
        if len(parts) == 4:
            return ".".join(parts[:3])
    except OSError:
        pass
    return None


def scan(prefix: str, ports: list[int], timeout: float = 0.5) -> list[tuple[str, int]]:
    found: list[tuple[str, int]] = []
    lock = threading.Lock()
    done = threading.Event()

    def probe(host: int) -> None:
        if done.is_set():
            return
        ip = f"{prefix}.{host}"
        for p in ports:
            try:
                s = socket.create_connection((ip, p), timeout=timeout)
            except OSError:
                continue
            try:
                s.settimeout(2.0)
                data = s.recv(64)
            except OSError:
                data = b""
            finally:
                try:
                    s.close()
                except OSError:
                    pass
            if data.startswith(b"#HELLO"):
                with lock:
                    found.append((ip, p))
                    done.set()
                return

    say(dim(f"扫描 {prefix}.1~254 的端口 {ports[0]}…{ports[-1]}（约 10 秒）"))
    threads = [threading.Thread(target=probe, args=(h,), daemon=True)
               for h in range(1, 255)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=14)
    return found


# ──────────────────────────── 看已存的日志 ────────────────────────────

def list_logs(folder: str) -> None:
    files = sorted(glob.glob(os.path.join(folder, "*.log")))
    if not files:
        say(f"{folder} 里还没有日志。先运行「tools\\看日志.py」收一份。")
        return
    say(bold(f"日志目录：{folder}"))
    for path in files:
        try:
            size = os.path.getsize(path)
            lines = 0
            first = last = ""
            with open(path, encoding="utf-8", errors="replace") as f:
                for line in f:
                    line = line.rstrip("\n")
                    if not line:
                        continue
                    lines += 1
                    if not first:
                        first = line
                    last = line
            say(f"  {os.path.basename(path):<26} {size/1024:7.1f} KB  {lines:6} 行")
            if first:
                say(dim(f"      首 {first[:70]}"))
            if last:
                say(dim(f"      末 {last[:70]}"))
        except OSError as e:
            say(red(f"  {path} 读不了：{e}"))
    say()
    say(dim("AI 直接读：tools/logs/latest.log"))


# ──────────────────────────── 主流程 ────────────────────────────

def main() -> int:
    global _COLOR

    ap = argparse.ArgumentParser(
        description="收手机 App 通过局域网推过来的日志（不需要 adb）")
    ap.add_argument("ip", nargs="?", default=None, help="手机 IP，不填则自动发现")
    ap.add_argument("--port", type=int, default=None,
                    help=f"手机日志端口（默认从 {PORT_BASE} 开始自动试）")
    ap.add_argument("--beacon-port", type=int, default=BEACON_PORT)
    ap.add_argument("--out", default=None, help="日志保存目录（默认 tools/logs）")
    ap.add_argument("--all", action="store_true", help="同时收多台设备")
    ap.add_argument("--once", type=float, default=0,
                    help="收多少秒后自动退出（给 AI 一次性取日志用）")
    ap.add_argument("--grep", default=None, help="只在屏幕上显示匹配这个正则的行")
    ap.add_argument("--level", default=None,
                    help="只看这个级别及以上：V/D/I/W/E/F（比如 W 表示 W E F）")
    ap.add_argument("--tail", type=int, default=0, help="连上时只显示最近 N 行历史")
    ap.add_argument("--scan", action="store_true", help="扫本网段找手机（广播被拦时用）")
    ap.add_argument("--list", action="store_true", help="列出已保存的日志")
    ap.add_argument("--no-color", action="store_true")
    ap.add_argument("--minutes", type=int, default=5, help="会话文件切分分钟数")
    ap.add_argument("--keep", type=int, default=6, help="保留最近几个会话文件")
    ap.add_argument("--quiet", action="store_true", help="屏幕少说话")
    args = ap.parse_args()

    # --level / --grep 在模块级函数里用，得写成全局
    global _LEVEL_MIN
    if args.level:
        lv = str(args.level).strip().upper()[:1]
        if lv in LEVEL_ORDER:
            _LEVEL_MIN = lv
        else:
            print(red("--level 只能是 V/D/I/W/E/F 之一，忽略：%s" % args.level))

    _COLOR = (not args.no_color) and getattr(sys.stdout, "isatty", lambda: False)()

    out_dir = args.out or DEFAULT_OUT

    if args.list:
        list_logs(out_dir)
        return 0

    writer = Writer(out_dir, minutes=args.minutes, keep=args.keep)
    writer.header([f"# 接收器启动 {time.strftime('%Y-%m-%d %H:%M:%S')}"])

    print_help(out_dir)

    # 键盘监听 + 停住时的进度提示
    _keyboard_listener()
    _status_ticker()

    # 1) 直接指定 IP
    target = None
    if args.ip:
        port = args.port or PORT_BASE
        target = (args.ip, port)
        say(dim(f"直连 {args.ip}:{port}"))

    # 2) 扫网段
    elif args.scan:
        prefix = local_prefix()
        if not prefix:
            say(red("拿不到本机网段，改用 --ip 指定手机 IP"))
            return 1
        ports = [args.port] if args.port else list(range(PORT_BASE, PORT_BASE + PORT_COUNT))
        hits = scan(prefix, ports)
        if not hits:
            say(red("没扫到。检查：手机 App 开着吗？同一个 WiFi 吗？"))
            return 1
        target = hits[0]
        say(green(f"扫到 {target[0]}:{target[1]}"))

    receiver = Receiver(args, writer)
    stop_at = time.time() + args.once if args.once else None

    try:
        if target:
            info = {"name": target[0], "ip": target[0], "port": target[1]}
            with receiver.lock:
                receiver.active[target] = ""
            receiver.serve(target[0], target[1], info)
            return 0

        # 3) 自动发现（默认）
        udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        udp.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            udp.bind(("0.0.0.0", args.beacon_port))
        except OSError as e:
            say(red(f"UDP {args.beacon_port} 绑定失败：{e}（是不是已经开了一个接收器？）"))
            return 1
        udp.settimeout(1.0)

        if not args.quiet:
            say(dim("等待手机广播…（打开 App，并确认和电脑在同一个 WiFi）"))
        last_tip = time.time()
        tip_shown = False

        while True:
            if stop_at and time.time() > stop_at:
                say(dim(f"--once {args.once} 秒到，收工"))
                break
            try:
                data, addr = udp.recvfrom(4096)
            except socket.timeout:
                # 排查提示只打一次，不再每 20 秒刷屏
                if not args.quiet and not tip_shown and time.time() - last_tip > 20:
                    tip_shown = True
                    say(dim("… 还没收到广播。① 同一 WiFi ② 关掉路由器『AP 隔离』"
                            " ③ 放行防火墙 ④ 或者 --scan / 直接给 IP"
                            "（这条只提示一次，不再刷屏）"))
                continue
            try:
                info = json.loads(data.decode("utf-8", "replace"))
            except Exception:
                continue
            if info.get("magic") != MAGIC:
                continue
            receiver.on_beacon(info, addr)
    except KeyboardInterrupt:
        say()
        say(dim("已退出"))
    finally:
        writer.close()

    return 0


if __name__ == "__main__":
    sys.exit(main())

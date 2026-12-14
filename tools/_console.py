#!/usr/bin/env python3
"""控制台编码统一处理。**所有 tools/ 下的脚本都先 import 这个**。

为什么要有这个文件
------------------
中文 Windows 的控制台默认代码页是 936（GBK）。Python 的输出编码又受
好几个东西影响：控制台代码页、PYTHONUTF8、PYTHONIOENCODING、是否重定向。
这几样一旦不一致，中文就变成乱码或问号，而这是最常见的翻车点。

本模块做一件事：**在脚本一开始就把它们全部对齐，之后不用再操心。**

它判断的顺序（这是经过实测的）
------------------------------
1. 如果输出不是接在控制台上（被重定向到文件/管道）→ 用 UTF-8 写，
   文件永远是对的，不需要迁就任何代码页。
2. 如果是真控制台 → 同时做两件事：
     · 把代码页切成 65001（UTF-8）
     · 把 sys.stdout/stderr 的编码也切成 utf-8
   两个必须一起改。只改一个的话：改代码页不改编码 → Python 还按 gbk 打包；
   改编码不改代码页 → cmd 按 936 解 UTF-8 字节，满屏乱码。
3. 编码里表示不了的字符（个别 emoji）降级成可读替代，绝不吐方框。

用法
----
在脚本最开头（import 其他东西之前）写：

    import _console
    _console.setup()

之后就正常 print，中文和 emoji 都能出来。
"""
from __future__ import annotations

import os
import sys

_DONE = False

# 目标编码表示不了的字符 -> 可读替代。宁可难看一点，也不要一堆方框。
_FALLBACK = {
    "\u2705": "[OK]",   # 白勾
    "\u274c": "[X]",    # 红叉
    "\u2714": "v",      # 实心勾
    "\u2716": "x",      # 实心叉
    "\u26a0": "!",      # 警告
    "\u2605": "*",      # 实心星
    "\u2606": "*",      # 空心星
    "\u2026": "...",    # 省略号
    "\ufe0f": "",       # 变体选择符（emoji 后缀，无宽度）
}

# 目标编码能表示、但显示效果差的字符 -> 换成 ASCII 更好认
_PRETTY = {
    "\u2192": "->",     # →
    "\u2190": "<-",     # ←
    "\u2191": "^^",     # ↑
    "\u2193": "vv",     # ↓
    "\u2500": "-",      # ─ 制表横线
}


def is_console() -> bool:
    """输出是不是真的接在控制台上（而不是被重定向）。"""
    try:
        stream = getattr(sys, "__stdout__", None) or sys.stdout
        return bool(stream.isatty())
    except Exception:
        return False


def target_encoding() -> str:
    """决定最终用哪种编码。"""
    if os.name != "nt":
        return "utf-8"
    if not is_console():
        return "utf-8"      # 重定向到文件：文件永远写 UTF-8
    return "utf-8"          # 真控制台：切到 UTF-8 最省事


def _switch_codepage(cp: int = 65001) -> None:
    """把 Windows 控制台的输入/输出代码页切成 cp。"""
    if os.name != "nt":
        return
    try:
        import ctypes

        k = ctypes.windll.kernel32
        k.SetConsoleOutputCP(cp)
        k.SetConsoleCP(cp)
    except Exception:
        pass


def _enable_vt() -> None:
    """打开 ANSI 颜色（Windows 10+ 需要显式开 VT 处理）。"""
    if os.name != "nt":
        return
    try:
        import ctypes

        k = ctypes.windll.kernel32
        handle = k.GetStdHandle(-11)
        mode = ctypes.c_uint32()
        if k.GetConsoleMode(handle, ctypes.byref(mode)):
            k.SetConsoleMode(handle, mode.value | 0x0004)
    except Exception:
        pass


def setup(force_utf8: bool = True) -> str:
    """一次性把编码环境调好。返回最终使用的编码名。

    force_utf8=False 时跟随系统代码页（一般不这么用）。
    """
    global _DONE
    enc = "utf-8" if force_utf8 else target_encoding()

    if not _DONE:
        _DONE = True

        # 1) 真控制台：先切代码页，再开颜色
        if is_console():
            if enc == "utf-8":
                _switch_codepage(65001)
            _enable_vt()

        # 2) 覆盖 PYTHONUTF8 / PYTHONIOENCODING 造成的影响
        for s in (sys.stdout, sys.stderr):
            try:
                s.reconfigure(encoding=enc, errors="replace")
            except Exception:
                pass

    return enc


def safe(text: str, encoding: str | None = None) -> str:
    """把表示不了的字符换成可读替代，绝不吐方框。"""
    if not isinstance(text, str):
        text = str(text)
    enc = encoding or "utf-8"
    try:
        text.encode(enc)
        return text
    except (UnicodeEncodeError, LookupError):
        pass

    for k, v in _PRETTY.items():
        text = text.replace(k, v)
    for k, v in _FALLBACK.items():
        text = text.replace(k, v)

    out = []
    for ch in text:
        try:
            ch.encode(enc)
            out.append(ch)
        except (UnicodeEncodeError, LookupError):
            out.append("?")
    return "".join(out)


def to_ascii(text: str) -> str:
    """强行转成纯 ASCII（给必须 ASCII 的地方用，比如写 bat/ini）。"""
    return text.encode("ascii", "replace").decode("ascii")


def pause(msg: str = "按回车关闭窗口") -> None:
    """等价于 bat 的 pause。双击运行时窗口才不会一闪就关。"""
    try:
        input("\n" + msg + " ...")
    except (EOFError, KeyboardInterrupt):
        pass

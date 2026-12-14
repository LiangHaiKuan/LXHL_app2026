#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""lhklog.core —— 日志接口的全部实现。

只做三件事，接口稳定、不依赖 UI：
  1. 找日志（latest.log / 会话文件，兼容旧路径）
  2. 解析（分级、抽错误/崩溃、抽点击轨迹）
  3. 出报告（AI 友好文本 / JSON 字典）

「抓新日志」通过调用现有的 tools/logview.py --once 实现，不重复造轮子。
"""
from __future__ import annotations

import glob
import io
import json
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)                       # 仓库根
TOOLS = os.path.join(ROOT, "tools")
LOG_DIR = os.path.join(TOOLS, "logs")
LATEST = os.path.join(LOG_DIR, "latest.log")
META = os.path.join(LOG_DIR, "latest.meta.json")

LINE_RE = re.compile(r"^(\d{2}:\d{2}:\d{2}\.\d{3}) ([VDIWEF])/(\S+) ?(.*)$")
LEVELS = ("V", "D", "I", "W", "E", "F")


# ───────────────────────── 找日志 ─────────────────────────

def latest_log_path() -> str | None:
    """返回最新的日志文件路径。

    优先按修改时间挑会话文件（latest.log 可能被上一次空接收覆盖成只有一行），
    没有会话文件再用 latest.log。找不到返回 None。
    """
    files = [
        p for p in glob.glob(os.path.join(LOG_DIR, "*.log"))
        if os.path.basename(p).lower() != "latest.log"
    ]
    if files:
        files.sort(key=lambda p: os.path.getmtime(p), reverse=True)
        return files[0]
    return LATEST if os.path.isfile(LATEST) else None


def read_lines(path: str | None = None) -> list[str]:
    """读日志为行列表（ tolerated 编码错误，绝不因乱码崩掉）。"""
    p = path or latest_log_path()
    if not p or not os.path.isfile(p):
        return []
    try:
        with io.open(p, encoding="utf-8", errors="replace") as f:
            return f.read().splitlines()
    except OSError:
        return []


def meta() -> dict:
    """读 latest.meta.json，摊平成一张表（设备/版本/分支/时间点）。

    原文件是嵌套的 {"captured_at":..., "device":{...}, "endpoint":...}，
    这里摊平，调用方不用记嵌套层级。
    """
    if not os.path.isfile(META):
        return {}
    try:
        with io.open(META, encoding="utf-8") as f:
            raw = json.load(f)
    except Exception:
        return {}
    dev = raw.get("device") if isinstance(raw.get("device"), dict) else {}
    return {
        "captured_at": raw.get("captured_at", ""),
        "endpoint": raw.get("endpoint", ""),
        "app_name": dev.get("name", ""),
        "app_ver": dev.get("ver", ""),
        "app_build": dev.get("build", ""),
        "branch": dev.get("branch", ""),
        "mode": dev.get("mode", ""),
        "device": dev.get("dev", ""),
        "ip": dev.get("ip", ""),
    }


# ───────────────────────── 解析 ─────────────────────────

def classify(lines: list[str]) -> dict:
    """按级别统计，并挑出问题行、崩溃行、点击行。"""
    counts: dict[str, int] = {k: 0 for k in LEVELS}
    counts["OTHER"] = 0
    problems: list[tuple[int, str]] = []
    crashes: list[tuple[int, str]] = []
    clicks: list[tuple[int, str]] = []

    for i, line in enumerate(lines):
        m = LINE_RE.match(line)
        if m:
            lv = m.group(2)
            counts[lv] = counts.get(lv, 0) + 1
            if lv in ("W", "E", "F"):
                problems.append((i, line))
            if lv == "F":
                crashes.append((i, line))
        else:
            counts["OTHER"] += 1

        up = line.upper()
        if "CLICK" in up:
            clicks.append((i, line))
        if "EXCEPTION" in up or "CRASH" in up or "未捕获异常" in line:
            if (i, line) not in crashes:
                crashes.append((i, line))
            if (i, line) not in problems:
                problems.append((i, line))

    return {
        "counts": counts,
        "problems": problems,
        "crashes": crashes,
        "clicks": clicks,
    }


def problems(lines: list[str] | None = None, limit: int = 80) -> list[str]:
    """只要 W/E/F 和崩溃行，带上下文合并。limit 是输出行数上限。"""
    lines = lines if lines is not None else read_lines()
    info = classify(lines)
    spans: list[tuple[int, int]] = []
    for i, _ in info["crashes"][:40]:
        lo, hi = max(0, i - 3), min(len(lines), i + 4)
        if spans and lo <= spans[-1][1]:
            spans[-1] = (spans[-1][0], max(spans[-1][1], hi))
        else:
            spans.append((lo, hi))

    out: list[str] = []
    crash_ids = {i for i, _ in info["crashes"]}
    for lo, hi in spans[:12]:
        out.append("… 第 %d-%d 行 …" % (lo + 1, hi))
        out.extend(lines[lo:hi])
        out.append("")

    others = [p for p in info["problems"] if p[0] not in crash_ids]
    for _i, line in others[:limit]:
        out.append(line)
    if len(out) > limit + 20:
        out = out[:limit + 20] + ["（还有更多，用 --tail 看完整日志）"]
    return out


def clicks(lines: list[str] | None = None, limit: int = 60) -> list[str]:
    """用户操作轨迹（T/CLICK），按时间顺序。"""
    lines = lines if lines is not None else read_lines()
    hit = [line for line in lines if "CLICK" in line.upper()]
    return hit[-limit:]


# ───────────────────────── 出报告 ─────────────────────────

def report(lines: list[str] | None = None, *, tail: int = 0,
           errors_only: bool = False, path: str | None = None) -> str:
    """生成给 AI 看的 markdown 摘要。

    tail=0 表示不附原文；tail=N 附最后 N 行。
    errors_only=True 时只出问题段，不出概况/点击/原文。
    """
    p = path or latest_log_path()
    lines = lines if lines is not None else read_lines(p)
    m = meta()
    info = classify(lines)

    out = []

    if not errors_only:
        out.append("# 日志摘要\n")
        out.append("| 项 | 值 |\n|---|---|")
        out.append("| 日志 | `%s` |" % (os.path.basename(p) if p else "无"))
        if m.get("captured_at"):
            out.append("| 抓取时间 | %s |" % m["captured_at"])
        for key, label in (
            ("app_name", "App"), ("app_ver", "版本"), ("app_build", "构建"),
            ("branch", "分支"), ("mode", "模式"),
            ("device", "设备"), ("endpoint", "地址"),
        ):
            if m.get(key):
                out.append("| %s | %s |" % (label, m[key]))
        out.append("| 总行数 | %d |" % len(lines))

        counts = info["counts"]
        out.append("\n**级别分布**：" + "  ".join(
            "%s=%d" % (k, counts.get(k, 0))
            for k in ("F", "E", "W", "I", "D", "V", "OTHER")
            if counts.get(k, 0)
        ))
        out.append("")

    probs = problems(lines)
    if info["problems"] or info["crashes"]:
        out.append("## 问题与崩溃（先看这里）\n")
        out.append("```")
        out.extend(probs)
        out.append("```\n")
    elif not errors_only:
        out.append("## 没有发现 W/E/F\n")

    if errors_only:
        return "\n".join(out)

    cks = clicks(lines)
    if cks:
        out.append("## 操作轨迹（最后 %d 次点击）\n" % len(cks))
        out.append("```")
        out.extend(cks)
        out.append("```\n")

    if tail > 0:
        out.append("## 最后 %d 行原文\n" % tail)
        out.append("```")
        out.extend(lines[-tail:])
        out.append("```\n")

    return "\n".join(out)


def analyze(*, tail: int = 0, errors_only: bool = False,
            path: str | None = None) -> str:
    """最常用的一句话接口：拿到分析好的日志文本。"""
    return report(tail=tail, errors_only=errors_only, path=path)


def as_dict(*, tail: int = 0, path: str | None = None) -> dict:
    """结构化输出（CLI --json 用），给程序消费。"""
    p = path or latest_log_path()
    lines = read_lines(p)
    info = classify(lines)
    return {
        "path": p,
        "meta": meta(),
        "counts": info["counts"],
        "problem_count": len(info["problems"]),
        "crash_count": len(info["crashes"]),
        "problems": [line for _, line in info["problems"][:100]],
        "clicks": [line for _, line in info["clicks"][-tail:]] if tail else [],
        "tail": lines[-tail:] if tail else [],
    }


# ───────────────────────── 抓新日志 ─────────────────────────

def capture(seconds: int = 20, *, ip: str | None = None,
            scan: bool = False, all_devices: bool = False) -> bool:
    """调现有 logview.py 抓一段新日志，写进 tools/logs/。

    返回是否成功启动接收器。这是唯一会「等」的接口（默认 20 秒）。
    """
    script = os.path.join(TOOLS, "logview.py")
    if not os.path.isfile(script):
        return False
    cmd = [sys.executable, script, "--once", str(seconds), "--no-color", "--quiet"]
    if ip:
        cmd.append(ip)
    if scan:
        cmd.append("--scan")
    if all_devices:
        cmd.append("--all")
    try:
        r = subprocess.run(cmd, cwd=ROOT, timeout=seconds + 40)
        return r.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def refresh(seconds: int = 20, **kw) -> str:
    """抓新日志并立刻返回分析报告（组合接口，最省事）。"""
    capture(seconds, **kw)
    return report(path=latest_log_path())

#!/usr/bin/env python3
"""lhklog —— 日志接口（给 AI / 脚本直接调用，不用手动发日志文件）。

设计目标
--------
以前：出问题 → 用户去 tools/logs/ 找文件 → 拖进对话 → AI 读。
现在：AI / 脚本调一个函数或一条命令，直接拿到「分析好的日志文本」。

三种用法
--------
1) 命令行（AI 最常用，一条命令出结果）：:

       python lhklog/cli.py                # 默认：最新日志的 AI 摘要
       python lhklog/cli.py --errors       # 只看错误和崩溃
       python lhklog/cli.py --tail 200     # 附最近 200 行原文
       python lhklog/cli.py --fresh 20     # 先抓 20 秒新日志再分析
       python lhklog/cli.py --json         # 结构化输出，给程序用

2) Python 里 import::

       from lhklog import analyze, latest_log_path
       print(analyze())

3) 只要原始数据::

       from lhklog import read_lines, problems, meta

兼容
----
数据源仍是 ``tools/logs/latest.log``（以及按时间切分的会话文件），
跟原来的「看日志.py / 导出日志.py / docs/AI-读日志.md」完全一致，
不引入新目录、不改变日志格式。
"""

from .core import (
    ROOT,
    LOG_DIR,
    LATEST,
    META,
    latest_log_path,
    read_lines,
    meta,
    classify,
    problems,
    clicks,
    report,
    analyze,
    capture,
    refresh,
)

__all__ = [
    "ROOT", "LOG_DIR", "LATEST", "META",
    "latest_log_path", "read_lines", "meta", "classify",
    "problems", "clicks", "report", "analyze", "capture", "refresh",
]

__version__ = "1.0.0"

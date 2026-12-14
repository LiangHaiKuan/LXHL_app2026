#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""lhklog 命令行入口 —— AI / 脚本直接调这一条命令拿日志。

用法（在仓库根目录执行）：:

    python lhklog/cli.py                 # 最新日志摘要（最常用）
    python lhklog/cli.py --errors        # 只看错误和崩溃
    python lhklog/cli.py --tail 200      # 附最近 200 行原文
    python lhklog/cli.py --fresh 20      # 先抓 20 秒新日志再分析
    python lhklog/cli.py --ip 192.168.1.5 --fresh 15   # 广播被拦时直连
    python lhklog/cli.py --json          # 结构化输出给程序

设计：输出走 stdout，纯文本/markdown，不带颜色、不带花哨边框，
方便 AI 直接读、脚本直接解析。所有诊断信息走 stderr。
"""
from __future__ import annotations

import argparse
import json
import os
import sys

# 两种调用方式都要能跑：
#   ① python lhklog\cli.py       —— 脚本方式，用同目录的 core
#   ② python -m lhklog.cli       —— 模块方式，用包内相对导入
try:
    from .core import (  # type: ignore
        analyze, as_dict, capture, latest_log_path, report,
    )
except ImportError:
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from core import (  # type: ignore  # noqa: E402
        analyze, as_dict, capture, latest_log_path, report,
    )


def main() -> int:
    ap = argparse.ArgumentParser(
        description="日志接口：一条命令拿到分析好的日志（不用手动发文件）")
    ap.add_argument("--errors", action="store_true", help="只输出错误和崩溃")
    ap.add_argument("--tail", type=int, default=0,
                    help="附最近 N 行原文（默认 0，不附）")
    ap.add_argument("--fresh", type=int, default=0, metavar="秒",
                    help="先抓 N 秒新日志再分析（手机需开 App、同 WiFi）")
    ap.add_argument("--ip", default=None, help="直连手机 IP（配合 --fresh）")
    ap.add_argument("--scan", action="store_true", help="扫网段找手机（配合 --fresh）")
    ap.add_argument("--all", action="store_true", dest="all_devices",
                    help="同时收多台手机（配合 --fresh）")
    ap.add_argument("--path", default=None, help="指定某个日志文件")
    ap.add_argument("--json", action="store_true", dest="as_json",
                    help="输出 JSON 字典，给程序消费")
    args = ap.parse_args()

    # 抓新日志
    if args.fresh > 0:
        ok = capture(args.fresh, ip=args.ip, scan=args.scan,
                     all_devices=args.all_devices)
        if not ok:
            print("注意：抓日志这一步没成功，下面分析的是已有日志。",
                  file=sys.stderr)

    path = args.path or latest_log_path()
    if not path or not os.path.isfile(path):
        print("还没有日志。先运行 tools/看日志.py，或用 --fresh 20 抓一段。",
              file=sys.stderr)
        return 1

    if args.as_json:
        print(json.dumps(as_dict(tail=args.tail, path=path),
                         ensure_ascii=False, indent=2))
    elif args.errors:
        print(report(path=path, errors_only=True))
    else:
        print(analyze(tail=args.tail, path=path))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

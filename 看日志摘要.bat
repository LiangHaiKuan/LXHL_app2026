@echo off
setlocal
title 日志摘要 - flutter-hello-demo

rem ============================================================
rem  双击本文件：直接出最新日志摘要（问题/崩溃 + 操作轨迹）
rem  把 .log 文件拖到本文件上：只看那一个文件
rem  也可在 cmd 里带参数：看日志摘要.bat --tail 200
rem  ※ 本文件是 GBK 编码，改它时别另存 UTF-8，否则中文会乱
rem ============================================================

set "ROOT=%~dp0"
set "PY="

rem 找 Python：优先 py 启动器，其次 PATH 里的 python
where py >nul 2>nul && set "PY=py -3"
if not defined PY where python >nul 2>nul && set "PY=python"

if not defined PY (
    echo [X] 没找到 Python。
    echo     请装 Python 3.9 或更新版本，安装时勾选 Add Python to PATH。
    echo     下载地址: https://www.python.org/downloads/windows/
    pause
    exit /b 1
)

set "CLI=%ROOT%lhklog\cli.py"
if not exist "%CLI%" (
    echo [X] 找不到 %CLI%
    echo     本文件要和 lhklog 文件夹放在同一层。
    pause
    exit /b 1
)

rem 拖进来的第一个参数是 .log 文件，就当路径用；否则原样转发参数
if /i "%~x1"==".log" (
    %PY% "%CLI%" --path "%~1" %2 %3 %4 %5
) else (
    %PY% "%CLI%" %*
)

echo.
echo -- 结束，按任意键关闭 --
pause >nul

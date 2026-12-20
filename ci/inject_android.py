#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""云端构建前注入 Android 构建参数：发布签名 + R8 收缩 + ABI 过滤。

背景：本仓库不带 android/ 目录，每次由 `flutter create` 现场生成骨架，
模板里 release 用的是每次 CI 随机生成的 debug 签名（覆盖安装必失败），
且默认把 x86 / x86_64 也打进包里（真机根本用不上，白占体积）。

这里一次性做四件事：
  1. 注入固定的发布签名（默认 ci/ble-release.jks）；
  2. 打开 minify（R8）+ shrinkResources，挂 ci/proguard-rules.pro；
  3. 在 defaultConfig 里写死 ABI：只留 armeabi-v7a + arm64-v8a
     （真机就这两种；x86/x86_64 是给模拟器的，直接不要）；
  4. 注入后逐项校验，缺一项就报错退出，绝不悄悄产出半成品。

用法：
  python3 ci/inject_android.py
  python3 ci/inject_android.py --keystore ci/debug.keystore --alias androiddebugkey \
      --store-pass android --key-pass android
  python3 ci/inject_android.py --no-minify        # 只做签名 + ABI 过滤
  python3 ci/inject_android.py --abis arm64-v8a   # 只出 64 位单架构

同时兼容 build.gradle.kts（新模板）和 build.gradle（旧模板）。
"""

import argparse
import os
import re
import shutil
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
APP_DIR = os.path.join(ROOT, "android", "app")
KTS = os.path.join(APP_DIR, "build.gradle.kts")
GRADLE = os.path.join(APP_DIR, "build.gradle")
PROGUARD_SRC = os.path.join(ROOT, "ci", "proguard-rules.pro")
PROGUARD_DST = os.path.join(APP_DIR, "proguard-rules.pro")
MANIFEST = os.path.join(APP_DIR, "src", "main", "AndroidManifest.xml")

# 通用基础模块（软件更新/反馈等）的原生支撑文件
FILE_PATHS_SRC = os.path.join(ROOT, "ci", "file_paths.xml")
FILE_PATHS_DST = os.path.join(APP_DIR, "src", "main", "res", "xml", "file_paths.xml")
MAIN_ACTIVITY_SRC = os.path.join(ROOT, "ci", "MainActivity.kt")

# 蓝牙权限：Android 12+ 走 SCAN/CONNECT（声明 neverForLocation 就不需要定位），
# Android 11 及以下仍要 BLUETOOTH + BLUETOOTH_ADMIN + 定位，否则扫不到设备。
BLE_MANIFEST_BLOCK = """
    <!-- ===== 蓝牙（SN 烧录必需）===== -->
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN"
        android:usesPermissionFlags="neverForLocation"
        tools:targetApi="s" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT"
        tools:targetApi="s" />
    <uses-permission android:name="android.permission.BLUETOOTH"
        android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN"
        android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"
        android:maxSdkVersion="30" />
    <!-- ===== 相机（单个号码烧录里扫码填 SN）===== -->
    <uses-permission android:name="android.permission.CAMERA" />
    <uses-feature android:name="android.hardware.camera"
        android:required="false" />
    <uses-feature android:name="android.hardware.camera.flash"
        android:required="false" />
    <uses-feature android:name="android.hardware.bluetooth_le"
        android:required="true" />
"""


def fail(msg):
    print("!! " + msg)
    sys.exit(1)


# ---------------------------------------------------------------- 签名
def signing_block(kts, args):
    # Gradle 的 file(...) 以 android/app 为基准目录，仓库根目录要往上两级
    store = "../../" + args.keystore.replace("\\", "/")
    if kts:
        return (
            '    signingConfigs {\n'
            '        create("release") {\n'
            '            storeFile = file("%s")\n'
            '            storePassword = "%s"\n'
            '            keyAlias = "%s"\n'
            '            keyPassword = "%s"\n'
            '        }\n'
            '    }\n\n'
        ) % (store, args.store_pass, args.alias, args.key_pass)
    return (
        "    signingConfigs {\n"
        "        release {\n"
        '            storeFile file("%s")\n'
        '            storePassword "%s"\n'
        '            keyAlias "%s"\n'
        '            keyPassword "%s"\n'
        "        }\n"
        "    }\n\n"
    ) % (store, args.store_pass, args.alias, args.key_pass)


def release_body(kts, minify):
    if kts:
        body = 'signingConfig = signingConfigs.getByName("release")'
        if minify:
            body += (
                "\n            isMinifyEnabled = true"
                "\n            isShrinkResources = true"
                '\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), '
                '"proguard-rules.pro")'
            )
        return body
    body = "signingConfig signingConfigs.release"
    if minify:
        body += (
            "\n            minifyEnabled true"
            "\n            shrinkResources true"
            "\n            proguardFiles getDefaultProguardFile('proguard-android-optimize.txt'), "
            "'proguard-rules.pro'"
        )
    return body


# ---------------------------------------------------------------- ABI
def abi_block(kts, abis):
    joined = ", ".join('"%s"' % a for a in abis)
    if kts:
        return (
            '        ndk {\n'
            '            abiFilters += listOf(%s)\n'
            '        }\n'
        ) % joined
    joined_g = ", ".join("'%s'" % a for a in abis)
    return (
        "        ndk {\n"
        "            abiFilters %s\n"
        "        }\n"
    ) % joined_g


# ---------------------------------------------------------------- 注入
def insert_after(src, pattern, block, label):
    m = re.search(pattern, src, re.M)
    if not m:
        fail("找不到 %s，模板变了" % label)
    return src[: m.end()] + "\n" + block + src[m.end():]


def inject(kts, args):
    path = KTS if kts else GRADLE
    src = open(path, encoding="utf-8").read()

    # 1) 签名配置
    if "signingConfigs.release" in src or 'signingConfigs.create("release")' in src \
            or 'create("release")' in src:
        print("签名配置已存在，跳过")
    else:
        src = insert_after(src, r"^android\s*\{\s*$", signing_block(kts, args), "android {")

    # 2) release buildType
    old = 'signingConfig = signingConfigs.getByName("debug")' if kts \
        else "signingConfig signingConfigs.debug"
    if old not in src:
        fail("找不到 release 的默认 debug 签名行（%s），模板变了" % old)
    src = src.replace(old, release_body(kts, args.minify), 1)

    # 3) ABI 过滤
    if "abiFilters" in src:
        print("abiFilters 已存在，跳过")
    else:
        src = insert_after(src, r"^    defaultConfig\s*\{\s*$",
                           abi_block(kts, args.abis).rstrip("\n"), "defaultConfig {")

    open(path, "w", encoding="utf-8", newline="\n").write(src)
    print("注入完成 -> %s" % os.path.basename(path))


def inject_manifest_ble():
    """把蓝牙权限写进 AndroidManifest.xml（flutter create 生成的模板没有）。"""
    if not os.path.isfile(MANIFEST):
        fail("找不到 AndroidManifest.xml")
    src = open(MANIFEST, encoding="utf-8").read()
    if "BLUETOOTH_SCAN" in src:
        print("蓝牙权限已存在，跳过 manifest 注入")
        return
    if "xmlns:tools" not in src:
        anchor = 'xmlns:android="http://schemas.android.com/apk/res/android"'
        if anchor not in src:
            fail("manifest 的 xmlns:android 声明找不到，模板变了")
        src = src.replace(
            anchor,
            anchor + '\n    xmlns:tools="http://schemas.android.com/tools"',
            1,
        )
    if "<application" not in src:
        fail("manifest 里没有 <application>，模板变了")
    src = src.replace("<application", BLE_MANIFEST_BLOCK.strip("\n") + "\n\n    <application", 1)
    open(MANIFEST, "w", encoding="utf-8", newline="\n").write(src)
    print("已注入蓝牙权限 -> AndroidManifest.xml")


def verify_manifest():
    body = open(MANIFEST, encoding="utf-8").read()
    # ACCESS_FINE_LOCATION 是安卓 11 及以下扫 BLE 的硬要求（12+ 靠 neverForLocation 免掉）
    for token in ("BLUETOOTH_SCAN", "BLUETOOTH_CONNECT", "ACCESS_FINE_LOCATION",
                  "CAMERA", "android.hardware.bluetooth_le"):
        if token not in body:
            fail("manifest 校验失败，缺少：%s" % token)
    print("manifest 校验通过：蓝牙 + 定位(≤安卓11) + 相机权限齐了")


def inject_manifest_common():
    """通用基础模块（软件更新 / 浏览器打开）需要的 manifest 项。"""
    src = open(MANIFEST, encoding="utf-8").read()
    if "xmlns:tools" not in src:
        anchor = 'xmlns:android="http://schemas.android.com/apk/res/android"'
        if anchor not in src:
            fail("manifest 的 xmlns:android 声明找不到，模板变了")
        src = src.replace(
            anchor,
            anchor + '\n    xmlns:tools="http://schemas.android.com/tools"',
            1,
        )

    perms = []
    if "REQUEST_INSTALL_PACKAGES" not in src:
        perms.append('    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />')
    if "WRITE_EXTERNAL_STORAGE" not in src:
        perms.append(
            '    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE"\n'
            '        android:maxSdkVersion="28" />'
        )
    if perms:
        block = "\n".join(perms) + "\n"
        if "<application" not in src:
            fail("manifest 里没有 <application>，模板变了")
        src = src.replace("<application", block + "\n    <application", 1)

    if "androidx.core.content.FileProvider" not in src:
        provider = (
            '        <!-- 通用基础模块·软件更新：把缓存里的 APK 交给系统安装器 -->\n'
            '        <provider\n'
            '            android:name="androidx.core.content.FileProvider"\n'
            '            android:authorities="${applicationId}.fileprovider"\n'
            '            android:exported="false"\n'
            '            android:grantUriPermissions="true">\n'
            '            <meta-data\n'
            '                android:name="android.support.FILE_PROVIDER_PATHS"\n'
            '                android:resource="@xml/file_paths"/>\n'
            '        </provider>\n'
        )
        if "</application>" not in src:
            fail("manifest 里没有 </application>，模板变了")
        src = src.replace("    </application>", provider + "    </application>", 1)

    if 'android:scheme="https"' not in src:
        intents = (
            '        <!-- 通用基础模块：用浏览器打开 https 链接（异常统计问卷） -->\n'
            '        <intent>\n'
            '            <action android:name="android.intent.action.VIEW"/>\n'
            '            <data android:scheme="https"/>\n'
            '        </intent>\n'
            '        <intent>\n'
            '            <action android:name="android.intent.action.VIEW"/>\n'
            '            <data android:scheme="http"/>\n'
            '        </intent>\n'
        )
        if "</queries>" in src:
            src = src.replace("</queries>", intents + "    </queries>", 1)
        else:
            src = src.replace(
                "</manifest>",
                "    <queries>\n" + intents + "    </queries>\n</manifest>",
                1,
            )

    open(MANIFEST, "w", encoding="utf-8", newline="\n").write(src)
    print("已注入通用模块 manifest 项（安装权限 / FileProvider / https queries）")


def verify_manifest_common():
    body = open(MANIFEST, encoding="utf-8").read()
    for token in (
        "REQUEST_INSTALL_PACKAGES",
        "WRITE_EXTERNAL_STORAGE",
        "androidx.core.content.FileProvider",
        "@xml/file_paths",
        'android:scheme="https"',
    ):
        if token not in body:
            fail("manifest 通用模块校验失败，缺少：%s" % token)
    print("manifest 通用模块校验通过：安装权限 + FileProvider + https queries 齐了")


def inject_native_updater():
    """复制 FileProvider 路径 xml，并用通用 updater 版本覆盖生成的 MainActivity.kt。"""
    if not os.path.isfile(FILE_PATHS_SRC):
        fail("缺少 ci/file_paths.xml")
    os.makedirs(os.path.dirname(FILE_PATHS_DST), exist_ok=True)
    shutil.copyfile(FILE_PATHS_SRC, FILE_PATHS_DST)
    print("已复制 file_paths.xml ->", FILE_PATHS_DST)

    if not os.path.isfile(MAIN_ACTIVITY_SRC):
        fail("缺少 ci/MainActivity.kt")
    targets = []
    for root, _dirs, files in os.walk(os.path.join(APP_DIR, "src", "main")):
        if "MainActivity.kt" in files:
            targets.append(os.path.join(root, "MainActivity.kt"))
    if not targets:
        # 兜底：按本仓库包名 com.lhk.sn_burn 写
        d = os.path.join(APP_DIR, "src", "main", "kotlin", "com", "lhk", "sn_burn")
        os.makedirs(d, exist_ok=True)
        targets = [os.path.join(d, "MainActivity.kt")]

    tpl = open(MAIN_ACTIVITY_SRC, encoding="utf-8").read()
    for target in targets:
        pkg = ""
        if os.path.isfile(target):
            for line in open(target, encoding="utf-8"):
                m = re.match(r"\s*package\s+([\w.]+)", line)
                if m:
                    pkg = m.group(1)
                    break
        if not pkg:
            pkg = "com.lhk.sn_burn"
        out = re.sub(r"^package\s+.*$", "package " + pkg, tpl, count=1, flags=re.M)
        open(target, "w", encoding="utf-8", newline="\n").write(out)
        print("已注入 MainActivity.kt（包名 %s）-> %s" % (pkg, target))


def verify_native_updater():
    if not os.path.isfile(FILE_PATHS_DST):
        fail("file_paths.xml 未复制成功")
    found = False
    for root, _dirs, files in os.walk(os.path.join(APP_DIR, "src", "main")):
        for f in files:
            if f == "MainActivity.kt":
                body = open(os.path.join(root, f), encoding="utf-8").read()
                if "common/native_updater" in body and "exportApk" in body:
                    found = True
    if not found:
        fail("MainActivity.kt 未注入 common/native_updater 通道")
    print("native updater 校验通过：common/native_updater + FileProvider xml 齐了")


def verify(kts, args):
    path = KTS if kts else GRADLE
    body = open(path, encoding="utf-8").read()
    low = body.lower()
    echo = open(PROGUARD_DST, encoding="utf-8").read() if os.path.isfile(PROGUARD_DST) else ""
    checks = [
        ("签名文件", os.path.basename(args.keystore)),
        ("签名块", 'create("release")' if kts else "signingconfigs.release"),
        ("abiFilters", "abifilters"),
        ("我们的 ABI", args.abis[0]),
    ]
    if args.minify:
        checks += [("minify", "minify"), ("shrinkResources", "shrinkresources"),
                   ("proguard", "proguard-rules.pro")]
    for label, token in checks:
        if token.lower() not in low and token.lower() not in echo.lower():
            fail("注入后校验失败，缺少：%s（%s）" % (label, token))
    print("校验通过：%s  签名=%s  ABI=%s  R8=%s"
          % (os.path.basename(path), args.keystore, ",".join(args.abis),
             "开" if args.minify else "关"))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--keystore", default="ci/ble-release.jks")
    p.add_argument("--alias", default="ble")
    p.add_argument("--store-pass", default="blebatch2026")
    p.add_argument("--key-pass", default="blebatch2026")
    p.add_argument("--abis", default="armeabi-v7a,arm64-v8a")
    p.add_argument("--no-minify", dest="minify", action="store_false")
    p.add_argument("--no-ble", dest="ble", action="store_false",
                   help="不注入蓝牙权限（纯离线工具用）")
    args = p.parse_args()
    args.abis = [a.strip() for a in args.abis.split(",") if a.strip()]

    jks = os.path.join(ROOT, args.keystore.replace("/", os.sep))
    if not os.path.isfile(jks):
        fail("缺少签名文件：%s" % args.keystore)
    if args.minify:
        if not os.path.isfile(PROGUARD_SRC):
            fail("缺少 ci/proguard-rules.pro")
        shutil.copyfile(PROGUARD_SRC, PROGUARD_DST)
        print("已复制 proguard-rules.pro ->", PROGUARD_DST)

    if os.path.isfile(KTS):
        kts = True
    elif os.path.isfile(GRADLE):
        kts = False
    else:
        fail("android/app 下既没有 build.gradle.kts 也没有 build.gradle")

    inject(kts, args)
    verify(kts, args)
    if args.ble:
        inject_manifest_ble()
        verify_manifest()
    inject_manifest_common()
    verify_manifest_common()
    inject_native_updater()
    verify_native_updater()


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""交互式文件加解密（AES-256，纯 Python 标准库，零依赖，代码里没有任何密码）。

双击本文件 / 在黑窗口运行 `python 加密解密.py` 后：
    第 1 步：输入密码（输入时不显示；加密、解密都用你输入的同一个密码）
    第 2 步：把文件拖进黑窗口，按回车
        - 拖入普通文件（如 解密-xxx.md） -> 加密，生成同目录的 原文件名.enc
        - 拖入 .enc 文件                -> 解密，生成去掉 .enc 后的原文件
    完成后再按回车关闭窗口。

支持任意文件名 / 任意数量文件（每次运行处理你拖进来的那一个），后续再加别的加密文件不用改脚本。

算法：PBKDF2-HMAC-SHA256（60 万次）→ AES-256-CTR + HMAC-SHA256（先加密后认证）。
密文每次随机 salt/nonce，同一明文每次密文不同；密码错误或密文被改会解密失败报错。
"""
from __future__ import annotations

import base64
import getpass
import hashlib
import hmac
import json
import os
import secrets
import sys
from pathlib import Path

if hasattr(sys.stdout, "reconfigure"):
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

FORMAT = "LXHL-AES-256-CTR-HMAC-SHA256-v1"
KDF_NAME = "pbkdf2-hmac-sha256"
ITERATIONS = 600_000
SALT_LEN = 16
NONCE_LEN = 16
MAC_LEN = 32


class CryptoError(Exception):
    pass


# ===================== 纯 Python AES-256（仅加密方向，CTR 复用加密） =====================

_SBOX = (
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
)
_RCON = (0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40)


def _xtime(a: int) -> int:
    a <<= 1
    if a & 0x100:
        a ^= 0x11B
    return a & 0xFF


class AES256:
    """AES-256 分组加密（16 字节块）。CTR 解密也用加密方向。"""

    def __init__(self, key: bytes):
        if len(key) != 32:
            raise ValueError("AES-256 需要 32 字节密钥")
        sbox = _SBOX
        w = [list(key[4 * i:4 * i + 4]) for i in range(8)]
        for i in range(8, 60):
            temp = w[i - 1][:]
            if i % 8 == 0:
                temp = temp[1:] + temp[:1]
                temp = [sbox[b] for b in temp]
                temp[0] ^= _RCON[i // 8 - 1]
            elif i % 8 == 4:
                temp = [sbox[b] for b in temp]
            w.append([w[i - 8][j] ^ temp[j] for j in range(4)])
        self.round_keys = [
            [b for word in w[4 * r:4 * r + 4] for b in word]
            for r in range(15)
        ]

    def encrypt_block(self, block: bytes) -> bytes:
        sbox = _SBOX
        rk = self.round_keys
        s = [block[i] ^ rk[0][i] for i in range(16)]
        for rnd in range(1, 15):
            t = [sbox[b] for b in s]
            for r in range(4):
                for c in range(4):
                    s[r + 4 * c] = t[r + 4 * ((c + r) % 4)]
            if rnd != 14:
                for c in range(4):
                    i = 4 * c
                    a0, a1, a2, a3 = s[i], s[i + 1], s[i + 2], s[i + 3]
                    t0 = a0 ^ a1 ^ a2 ^ a3
                    s[i] = a0 ^ t0 ^ _xtime(a0 ^ a1)
                    s[i + 1] = a1 ^ t0 ^ _xtime(a1 ^ a2)
                    s[i + 2] = a2 ^ t0 ^ _xtime(a2 ^ a3)
                    s[i + 3] = a3 ^ t0 ^ _xtime(a3 ^ a0)
            k = rk[rnd]
            s = [s[i] ^ k[i] for i in range(16)]
        return bytes(s)


def _ctr_xor(aes: AES256, nonce: bytes, data: bytes) -> bytes:
    """CTR 模式：nonce 作 16 字节初始计数器，逐块加 1（大端）。"""
    out = bytearray(len(data))
    counter = int.from_bytes(nonce, "big")
    mask = (1 << 128) - 1
    for off in range(0, len(data), 16):
        ks = aes.encrypt_block(counter.to_bytes(16, "big"))
        chunk = data[off:off + 16]
        for i in range(len(chunk)):
            out[off + i] = chunk[i] ^ ks[i]
        counter = (counter + 1) & mask
    return bytes(out)


# ===================== 加解密封装 =====================

def _derive_keys(password: str, salt: bytes, iterations: int):
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations, dklen=64)
    return dk[:32], dk[32:]


def _compute_mac(mac_key: bytes, iterations: int, salt: bytes, nonce: bytes, ciphertext: bytes) -> bytes:
    h = hmac.new(mac_key, digestmod=hashlib.sha256)
    h.update(b"LXHL-ACCOUNT-ENC|")
    h.update(FORMAT.encode("ascii"))
    h.update(b"|")
    h.update(str(iterations).encode("ascii"))
    h.update(b"|")
    h.update(salt)
    h.update(nonce)
    h.update(ciphertext)
    return h.digest()


def encrypt_bytes(plaintext: bytes, password: str) -> bytes:
    salt = secrets.token_bytes(SALT_LEN)
    nonce = secrets.token_bytes(NONCE_LEN)
    enc_key, mac_key = _derive_keys(password, salt, ITERATIONS)
    ciphertext = _ctr_xor(AES256(enc_key), nonce, plaintext)
    tag = _compute_mac(mac_key, ITERATIONS, salt, nonce, ciphertext)
    obj = {
        "format": FORMAT,
        "kdf": KDF_NAME,
        "iterations": ITERATIONS,
        "cipher": "AES-256-CTR",
        "mac": "HMAC-SHA256",
        "salt": base64.b64encode(salt).decode("ascii"),
        "nonce": base64.b64encode(nonce).decode("ascii"),
        "tag": base64.b64encode(tag).decode("ascii"),
        "data": base64.b64encode(ciphertext).decode("ascii"),
    }
    return (json.dumps(obj, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def decrypt_bytes(blob: bytes, password: str) -> bytes:
    try:
        obj = json.loads(blob.decode("utf-8"))
    except Exception:
        raise CryptoError("密文不是有效的加密文件，可能损坏或选错了文件")
    if not isinstance(obj, dict) or obj.get("format") != FORMAT:
        raise CryptoError("文件格式不是本脚本的加密文件")
    try:
        iterations = int(obj["iterations"])
        if iterations < 10_000 or iterations > 10_000_000:
            raise ValueError("iterations 越界")
        salt = base64.b64decode(obj["salt"], validate=True)
        nonce = base64.b64decode(obj["nonce"], validate=True)
        tag = base64.b64decode(obj["tag"], validate=True)
        ciphertext = base64.b64decode(obj["data"], validate=True)
    except Exception:
        raise CryptoError("密文字段缺失或损坏")
    if len(salt) != SALT_LEN or len(nonce) != NONCE_LEN or len(tag) != MAC_LEN:
        raise CryptoError("密文字段长度不对，文件可能损坏")
    enc_key, mac_key = _derive_keys(password, salt, iterations)
    expect = _compute_mac(mac_key, iterations, salt, nonce, ciphertext)
    if not hmac.compare_digest(expect, tag):
        raise CryptoError("解密失败：密码错误，或密文被改动/损坏")
    return _ctr_xor(AES256(enc_key), nonce, ciphertext)


# ===================== 交互流程 =====================

def _write_file(path: Path, data: bytes) -> None:
    tmp = path.with_name(path.name + ".tmp")
    try:
        tmp.write_bytes(data)
        os.replace(str(tmp), str(path))
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass


def _ask_password() -> str:
    tty = sys.stdin.isatty()
    while True:
        try:
            if tty:
                pwd = getpass.getpass("第 1 步  请输入密码（输入时不显示）：")
            else:
                # 非交互环境（管道/测试）回退到普通读取
                pwd = input("第 1 步  请输入密码：")
        except (EOFError, KeyboardInterrupt):
            raise CryptoError("已取消")
        if pwd:
            return pwd
        print("密码不能为空，请重新输入。")


def _ask_file() -> Path:
    while True:
        try:
            print()
            raw = input("第 2 步  把文件拖进这个窗口，然后按回车：")
        except (EOFError, KeyboardInterrupt):
            raise CryptoError("已取消")
        raw = raw.strip()
        if len(raw) >= 2 and raw[0] == raw[-1] and raw[0] in ("'", '"'):
            raw = raw[1:-1]
        raw = raw.strip()
        if not raw:
            print("没有收到文件路径，请重新拖入文件后按回车。")
            continue
        path = Path(raw).expanduser()
        if path.is_file():
            return path
        print("找不到文件：%s" % raw)
        print("请重新把文件拖进窗口（或手动输入完整路径）后再按回车。")


def _do_decrypt(path: Path, password: str) -> None:
    plain = decrypt_bytes(path.read_bytes(), password)
    out = path.with_name(path.name[:-4])  # 去掉 .enc
    if out.exists():
        if out.read_bytes() == plain:
            print("\n✅ 明文已经存在且内容一致，未改动：%s" % out)
            return
        ans = input("\n目标明文已存在且内容不同：%s\n是否用解密结果覆盖？(y/N)：" % out).strip().lower()
        if ans not in ("y", "yes", "是"):
            alt = out.with_name(out.name + ".decrypted")
            _write_file(alt, plain)
            print("已另存为：%s" % alt)
            return
    _write_file(out, plain)
    print("\n✅ 解密成功：%s（%d 字节）" % (out, len(plain)))


def _do_encrypt(path: Path, password: str) -> None:
    data = path.read_bytes()
    out = path.with_name(path.name + ".enc")
    if out.exists():
        try:
            if decrypt_bytes(out.read_bytes(), password) == data:
                print("\n✅ 密文已是最新，无需更新：%s" % out)
                return
        except CryptoError:
            pass
    blob = encrypt_bytes(data, password)
    _write_file(out, blob)
    print("\n✅ 加密成功：%s（明文 %d 字节 → 密文 %d 字节）" % (out, len(data), len(blob)))
    print("   把 %s 和 加密解密.py 同步到 GitHub 即可" % out.name)


def main() -> int:
    print("=" * 56)
    print("  AES-256 文件加解密（拖入 .enc 解密，拖入普通文件加密）")
    print("=" * 56)
    try:
        password = _ask_password()
        path = _ask_file()
        if path.name.lower().endswith(".enc"):
            _do_decrypt(path, password)
        else:
            _do_encrypt(path, password)
    except CryptoError as e:
        print("\n❌ %s" % e)
    except KeyboardInterrupt:
        print("\n已取消")
    try:
        input("\n按回车键退出...")
    except (EOFError, KeyboardInterrupt):
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())

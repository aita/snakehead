# SPDX-License-Identifier: MIT
import base64
import binascii
import copy
import hashlib
import struct
import textwrap
import zlib
from dataclasses import dataclass
from enum import Enum

from harness import run

BLOCK = bytes(range(256)) * 64
SMALL = b"hello world"
PAIR = struct.Struct(">HH")


def pack(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(struct.pack("<IHd", i, i & 0xFFFF, 1.5))
    return t


def unpack(n: int) -> int:
    data = struct.pack("<IHd", 7, 8, 1.5)
    t = 0
    for i in range(n):
        a, b, c = struct.unpack("<IHd", data)
        t += a + b
    return t


def unpack_from(n: int) -> int:
    t = 0
    for i in range(n):
        t += PAIR.unpack_from(BLOCK, i % 1000)[0]
    return t


def sha256_small(n: int) -> int:
    t = 0
    for _ in range(n):
        t += len(hashlib.sha256(SMALL).hexdigest())
    return t


def sha256_big(n: int) -> int:
    t = 0
    for _ in range(n):
        t += hashlib.sha256(BLOCK).digest()[0]
    return t


def md5_big(n: int) -> int:
    t = 0
    for _ in range(n):
        t += hashlib.md5(BLOCK).digest()[0]
    return t


def sha1_big(n: int) -> int:
    t = 0
    for _ in range(n):
        t += hashlib.sha1(BLOCK).digest()[0]
    return t


def sha512_big(n: int) -> int:
    t = 0
    for _ in range(n):
        t += hashlib.sha512(BLOCK).digest()[0]
    return t


def blake2_big(n: int) -> int:
    t = 0
    for _ in range(n):
        t += hashlib.blake2b(BLOCK).digest()[0]
    return t


def crc(n: int) -> int:
    t = 0
    for _ in range(n):
        t += zlib.crc32(BLOCK) & 15
    return t


def b64(n: int) -> int:
    t = 0
    for _ in range(n):
        t += len(base64.b64decode(base64.b64encode(BLOCK)))
    return t


def hexlify(n: int) -> int:
    t = 0
    for _ in range(n):
        t += len(binascii.unhexlify(binascii.hexlify(BLOCK)))
    return t


@dataclass
class Node:
    name: str
    children: list[int]


class Color(Enum):
    RED = 1
    GREEN = 2


def copy_list(n: int) -> int:
    a = list(range(100))
    t = 0
    for _ in range(n):
        t += len(copy.copy(a))
    return t


def copy_object(n: int) -> int:
    a = Node("a", [1, 2])
    t = 0
    for _ in range(n):
        t += len(copy.copy(a).children)
    return t


def deepcopy_nested(n: int) -> int:
    a = {str(i): [i, i + 1, i + 2] for i in range(20)}
    t = 0
    for _ in range(n):
        t += len(copy.deepcopy(a))
    return t


def deepcopy_objects(n: int) -> int:
    a = [Node(str(i), [i, i]) for i in range(20)]
    t = 0
    for _ in range(n):
        t += len(copy.deepcopy(a))
    return t


def enum_lookup(n: int) -> int:
    t = 0
    for i in range(n):
        c = Color(i % 2 + 1)
        if c is Color.RED:
            t += c.value
    return t


def wrap(n: int) -> int:
    text = "The quick brown fox jumped over the lazy dog. " * 10
    t = 0
    for _ in range(n):
        t += len(textwrap.wrap(text, 40))
    return t


run("struct.pack", pack)
run("struct.unpack", unpack)
run("Struct.unpack_from", unpack_from)
run("sha256 11B", sha256_small)
run("sha256 16KB", sha256_big)
run("md5 16KB", md5_big)
run("sha1 16KB", sha1_big)
run("sha512 16KB", sha512_big)
run("blake2b 16KB", blake2_big)
run("crc32 16KB", crc)
run("base64 16KB", b64)
run("hexlify 16KB", hexlify)
run("copy.copy(list)", copy_list)
run("copy.copy(object)", copy_object)
run("deepcopy dict of lists", deepcopy_nested)
run("deepcopy list of objects", deepcopy_objects)
run("Enum(value)", enum_lookup)
run("textwrap.wrap", wrap)

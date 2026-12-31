# SPDX-License-Identifier: MIT
"""Compression, encodings of bytes, pickle, zipped files, HMAC."""

import base64
import binascii
import bz2
import gzip
import hashlib
import hmac
import lzma
import pickle
import quopri
import zlib
from dataclasses import dataclass

from harness import run

LINES = "".join([f"{i} the quick brown fox {i * 7919 % 10007}\n" for i in range(500)]).encode()
BLOCK = bytes([i * 7919 % 251 for i in range(16384)])
SMALL = b"hello world"


@dataclass
class Point:
    x: int
    y: float
    name: str


def zlib_compress_17kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(zlib.decompress(zlib.compress(LINES[i % 7 :])))
    return t


def zlib_decompress_17kb(n: int) -> int:
    t = 0
    z = zlib.compress(LINES)
    for i in range(n):
        t += len(zlib.decompress(z))
    return t


def gzip_roundtrip_17kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(gzip.decompress(gzip.compress(LINES)))
    return t


def bz2_compress_17kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += bz2.compress(LINES[i % 7 :])[0]
    return t


def bz2_decompress_17kb(n: int) -> int:
    t = 0
    z = bz2.compress(LINES)
    for i in range(n):
        t += len(bz2.decompress(z))
    return t


def lzma_compress_17kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += lzma.compress(LINES[i % 7 :])[0]
    return t


def lzma_decompress_17kb(n: int) -> int:
    t = 0
    z = lzma.compress(LINES)
    for i in range(n):
        t += len(lzma.decompress(z))
    return t


def adler32_16kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += zlib.adler32(BLOCK, i) % 1000
    return t


def hmac_sha256_11b(n: int) -> int:
    t = 0
    for i in range(n):
        t += hmac.new(b"key", SMALL, hashlib.sha256).digest()[0]
    return t


def hmac_compare_digest(n: int) -> int:
    t = 0
    for i in range(n):
        t += hmac.compare_digest(BLOCK[:32], BLOCK[:32])
    return t


def sha512_11b(n: int) -> int:
    t = 0
    for i in range(n):
        t += hashlib.sha512(SMALL).digest()[0]
    return t


def md5_11b(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(hashlib.md5(SMALL).hexdigest())
    return t


def sha3_256_16kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += hashlib.sha3_256(BLOCK).digest()[0]
    return t


def blake2s_16kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += hashlib.blake2s(BLOCK).digest()[0]
    return t


def sha256_update_64b_x100(n: int) -> int:
    t = 0
    part = BLOCK[:64]
    for i in range(n):
        h = hashlib.sha256()
        for k in range(100):
            h.update(part)
        t += h.digest()[0]
    return t


def b64decode_16kb(n: int) -> int:
    t = 0
    z = base64.b64encode(BLOCK)
    for i in range(n):
        t += len(base64.b64decode(z))
    return t


def urlsafe_b64encode_11b(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(base64.urlsafe_b64encode(SMALL))
    return t


def b32encode_1kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(base64.b32encode(BLOCK[:1024]))
    return t


def b32decode_1kb(n: int) -> int:
    t = 0
    z = base64.b32encode(BLOCK[:1024])
    for i in range(n):
        t += len(base64.b32decode(z))
    return t


def b85encode_1kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(base64.b85encode(BLOCK[:1024]))
    return t


def b85decode_1kb(n: int) -> int:
    t = 0
    z = base64.b85encode(BLOCK[:1024])
    for i in range(n):
        t += len(base64.b85decode(z))
    return t


def unhexlify_16kb(n: int) -> int:
    t = 0
    z = binascii.hexlify(BLOCK)
    for i in range(n):
        t += len(binascii.unhexlify(z))
    return t


def quopri_1kb(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(quopri.decodestring(quopri.encodestring(BLOCK[:1024])))
    return t


def pickle_dumps_list__item(n: int) -> int:
    t = 0
    xs = [k * 7919 for k in range(1000)]
    for i in range(n):
        t += len(pickle.dumps(xs))
    return t


def pickle_dumps_dict__item(n: int) -> int:
    t = 0
    d = {f"key{k}": [k, k + 1] for k in range(200)}
    for i in range(n):
        t += len(pickle.dumps(d))
    return t


def pickle_dumps_objects__item(n: int) -> int:
    t = 0
    ps = [Point(k, k / 2, f"p{k}") for k in range(200)]
    for i in range(n):
        t += len(pickle.dumps(ps))
    return t


def pickle_loads_list(n: int) -> int:
    t = 0
    z = pickle.dumps([k * 7919 for k in range(1000)])
    for _ in range(n):
        held = pickle.loads(z)
        assert isinstance(held, list)
        t += len(held)
    return t


def pickle_loads_objects(n: int) -> int:
    t = 0
    z = pickle.dumps([Point(k, k / 2, f"p{k}") for k in range(200)])
    for _ in range(n):
        held = pickle.loads(z)
        assert isinstance(held, list)
        t += len(held)
    return t



run("zlib.compress 17KB", zlib_compress_17kb)
run("zlib.decompress 17KB", zlib_decompress_17kb)
run("gzip roundtrip 17KB", gzip_roundtrip_17kb)
run("bz2.compress 17KB", bz2_compress_17kb)
run("bz2.decompress 17KB", bz2_decompress_17kb)
run("lzma.compress 17KB", lzma_compress_17kb)
run("lzma.decompress 17KB", lzma_decompress_17kb)
run("adler32 16KB", adler32_16kb)
run("hmac sha256 11B", hmac_sha256_11b)
run("hmac.compare_digest", hmac_compare_digest)
run("sha512 11B", sha512_11b)
run("md5 11B", md5_11b)
run("sha3_256 16KB", sha3_256_16kb)
run("blake2s 16KB", blake2s_16kb)
run("sha256 update 64B x100", sha256_update_64b_x100)
run("b64decode 16KB", b64decode_16kb)
run("urlsafe_b64encode 11B", urlsafe_b64encode_11b)
run("b32encode 1KB", b32encode_1kb)
run("b32decode 1KB", b32decode_1kb)
run("b85encode 1KB", b85encode_1kb)
run("b85decode 1KB", b85decode_1kb)
run("unhexlify 16KB", unhexlify_16kb)
run("quopri 1KB", quopri_1kb)
run("pickle.dumps list /item", pickle_dumps_list__item, 1000)
run("pickle.dumps dict /item", pickle_dumps_dict__item, 200)
run("pickle.dumps objects /item", pickle_dumps_objects__item, 200)
run("pickle.loads list /item", pickle_loads_list, 1000)
run("pickle.loads objects /item", pickle_loads_objects, 200)

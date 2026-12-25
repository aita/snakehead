"""Files written from a bytearray and a memoryview, and read into a memoryview; and the other modules' data."""
import binascii
import hashlib
import io
import os
import tempfile
import zlib
from pathlib import Path


def written(path: str, a: bytearray) -> None:
    v = memoryview(a)
    with open(path, "wb") as f:
        print(f.write(a), f.write(v), f.write(v[2:6]), f.write(v.cast("I")), f.write(v[3:3]), f.write(memoryview(b"abc")[1:]))
    with open(path, "ab", buffering=0) as raw:
        print(raw.write(a), raw.write(v[1:3]))
    with open(path, "r+b") as g:
        g.seek(5)
        print(g.write(v[:4]), g.write(a))
    print(Path(path).read_bytes().hex())
    print(Path(path).write_bytes(v[4:9]), Path(path).read_bytes())
    fd = os.open(path, os.O_RDWR)
    print(os.write(fd, v[:3]), os.write(fd, a))
    os.close(fd)
    print(Path(path).read_bytes().hex())


def read(path: str, a: bytearray) -> None:
    v = memoryview(a)
    Path(path).write_bytes(bytes(range(100, 130)))
    with open(path, "rb") as f:
        print(f.readinto(v[1:5]), a.hex())
        print(f.readinto(v.cast("I")), a.hex())
        print(f.readinto(v[2:2]), f.readinto1(v[:3]), a.hex())
        f.seek(-3, 2)
        print(f.readinto(v), a.hex())
        try:
            f.readinto(v.toreadonly())
        except TypeError as e:
            print(e)
    with open(path, "rb", buffering=0) as raw:
        print(raw.readinto(v[:6]), a.hex())
    big = bytearray(300_000)
    Path(path).write_bytes(bytes(i % 251 for i in range(300_000)))
    whole = memoryview(big)
    with open(path, "rb") as f:
        at = 0
        while n := f.readinto(whole[at : at + 70_000]):
            at += n
    print(at, zlib.crc32(whole), zlib.crc32(big) == zlib.crc32(bytes(big)))


def in_memory(a: bytearray) -> None:
    v = memoryview(a)
    b = io.BytesIO()
    print(b.write(v[1:3]), b.write(a), b.getvalue().hex())
    b.seek(1)
    print(b.readinto(v[4:]), a.hex())
    v.release()
    for k in range(2):
        try:
            print(b.write(v) if k == 0 else b.readinto(v))
        except (TypeError, ValueError) as e:
            print(type(e).__name__, e)


def others(a: bytearray) -> None:
    v = memoryview(a)
    h = hashlib.sha256(v[2:])
    h.update(a)
    print(h.hexdigest() == hashlib.sha256(bytes(a[2:]) + bytes(a)).hexdigest())
    print(binascii.hexlify(v[:4]), binascii.crc32(v) == zlib.crc32(a), zlib.decompress(memoryview(zlib.compress(v))) == a)


def main() -> None:
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "x")
        written(path, bytearray(range(1, 13)))
        read(path, bytearray(12))
    in_memory(bytearray(range(8)))
    others(bytearray(range(50, 80)))


main()

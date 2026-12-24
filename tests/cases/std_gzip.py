# gzip against CPython: members, headers with each field, damaged and cut data. Deflate's own bytes depend
# on zlib's version, so only the header's are printed.
import gzip
import random
import struct
import zlib


def tried(data: bytes) -> str:
    try:
        return f"{len(gzip.decompress(data))} bytes"
    except gzip.BadGzipFile as e:
        return f"BadGzipFile {e}"
    except EOFError as e:
        return f"EOFError {e}"
    except zlib.error:
        return "zlib.error"


def member(data: bytes, flag: int, extra: bytes) -> bytes:
    """a member whose header has the fields of flag"""
    body = zlib.compressobj(wbits=-15)
    raw = body.compress(data) + body.flush()
    return b"\x1f\x8b\x08" + bytes([flag]) + b"\0\0\0\0\0\xff" + extra + raw + zlib.crc32(data).to_bytes(4, "little") + len(data).to_bytes(4, "little")


def main() -> None:
    rng = random.Random(5)
    for size in (0, 1, 100, 5000, 70000):
        data = bytes([rng.randrange(1 + size % 250) for _ in range(size)])
        for level in (0, 1, 6, 9):
            packed = gzip.compress(data, level, mtime=1234567890.75)
            print(size, level, packed[:10], gzip.decompress(packed) == data, zlib.decompress(packed, wbits=31) == data)
    text = b"some text, some more text\n" * 40
    packed = gzip.compress(text)
    print(packed[:10], gzip.compress(text, mtime=0) == packed)
    print(gzip.decompress(packed + packed) == text * 2, gzip.decompress(packed + b"\0" * 9 + packed + b"\0") == text * 2)
    print(gzip.decompress(b""), tried(b"\0"), tried(packed + b"rest"), tried(b"\x1f"), tried(b"PK\x03\x04"))
    fields = {4: b"\x03\0abc", 8: b"name.txt\0", 16: b"a comment\0", 2: b"\0\0"}
    for flag in range(0, 32, 2):
        extra = b"".join([fields[bit] for bit in (4, 8, 16, 2) if flag & bit])
        whole = member(text, flag, extra)
        print(flag, tried(whole), tried(whole[:10 + len(extra)]), tried(whole[:9 + len(extra)]))
    for cut in (2, 9, 10, 15, len(packed) - 9, len(packed) - 8, len(packed) - 1):
        print(str(cut) if cut < 20 else "end", tried(packed[:cut]))
    for at in (0, 1, 2, len(packed) - 8, len(packed) - 1):
        print(str(at) if at < 20 else "end", tried(packed[:at] + bytes([packed[at] ^ 1]) + packed[at + 1:]))
    for bad in (-1, 2**32):
        try:
            gzip.compress(text, mtime=bad)
        except struct.error as e:
            print(e)
    try:
        gzip.compress(text, 10)
    except zlib.error as e:
        print(e)


main()

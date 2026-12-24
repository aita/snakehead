# zlib against CPython: round trips of random data by every level, strategy and container, streams
# in pieces, damaged streams, the objects' state, the checksums, and the errors. What deflate writes
# is not printed: it is the library's, and CPython may have another version of it.
import random
import zlib

TEXT = b"Snakehead compiles a typed subset of Python to C++. " * 6 + bytes(range(256))
STREAM = bytes.fromhex(
    "789c0bce4bcc4ecd484d4c5148cecf2dc8cc492d56485428a92c484d51282e4d2a4e2d51c84f5308a82cc9c8cf5328c95770"
    "d6d6d653081ed5a3c0c0c8c4ccc2cac6cec1c9c5cdc3cbc72f2028242c222a262e2129252d232b27afa0a8a4aca2aaa6aea1"
    "a9a5ada3aba76f6068646c626a666e6169656d636b67efe0e8e4ece2eae6eee1e9e5ede3ebe71f1018141c121a161e111915"
    "1d131b179f9098949c929a969e9199959d939b975f5058545c525a565e5159555d535b57dfd0d8d4dcd2dad6ded1d9d5ddd3"
    "dbd73f61e2a4c953a64e9b3e63e6acd973e6ce9bbf60e1a2c54b962e5bbe62e5aad56bd6ae5bbf61e3a6cd5bb66edbbe63e7"
    "aedd7bf6eedb7fe0e0a1c3478e1e3b7ee2e4a9d367ce9e3b7fe1e2a5cb57ae5ebb7ee3e6addb77eedebbffe0e1a3c74f9e3e"
    "7bfee2e5abd76fdebe7bffe1e3a7cf5fbe7efbfee3e7afdf7ffefefb0f00924cec35")
RAW = bytes.fromhex(
    "0bce4bcc4ecd484d4c5148cecf2dc8cc492d56485428a92c484d51282e4d2a4e2d51c84f5308a82cc9c8cf5328c95770d6d6"
    "d653081ed5a3c0c0c8c4ccc2cac6cec1c9c5cdc3cbc72f2028242c222a262e2129252d232b27afa0a8a4aca2aaa6aea1a9a5"
    "ada3aba76f6068646c626a666e6169656d636b67efe0e8e4ece2eae6eee1e9e5ede3ebe71f1018141c121a161e1119151d13"
    "1b179f9098949c929a969e9199959d939b975f5058545c525a565e5159555d535b57dfd0d8d4dcd2dad6ded1d9d5ddd3dbd7"
    "3f61e2a4c953a64e9b3e63e6acd973e6ce9bbf60e1a2c54b962e5bbe62e5aad56bd6ae5bbf61e3a6cd5bb66edbbe63e7aedd"
    "7bf6eedb7fe0e0a1c3478e1e3b7ee2e4a9d367ce9e3b7fe1e2a5cb57ae5ebb7ee3e6addb77eedebbffe0e1a3c74f9e3e7bfe"
    "e2e5abd76fdebe7bffe1e3a7cf5fbe7efbfee3e7afdf7ffefefb0f00")
GZIP = bytes.fromhex(
    "1f8b08000000000000030bce4bcc4ecd484d4c5148cecf2dc8cc492d56485428a92c484d51282e4d2a4e2d51c84f5308a82c"
    "c9c8cf5328c95770d6d6d653081ed5a3c0c0c8c4ccc2cac6cec1c9c5cdc3cbc72f2028242c222a262e2129252d232b27afa0"
    "a8a4aca2aaa6aea1a9a5ada3aba76f6068646c626a666e6169656d636b67efe0e8e4ece2eae6eee1e9e5ede3ebe71f101814"
    "1c121a161e1119151d131b179f9098949c929a969e9199959d939b975f5058545c525a565e5159555d535b57dfd0d8d4dcd2"
    "dad6ded1d9d5ddd3dbd73f61e2a4c953a64e9b3e63e6acd973e6ce9bbf60e1a2c54b962e5bbe62e5aad56bd6ae5bbf61e3a6"
    "cd5bb66edbbe63e7aedd7bf6eedb7fe0e0a1c3478e1e3b7ee2e4a9d367ce9e3b7fe1e2a5cb57ae5ebb7ee3e6addb77eedebb"
    "ffe0e1a3c74f9e3e7bfee2e5abd76fdebe7bffe1e3a7cf5fbe7efbfee3e7afdf7ffefefb0f00554e90fe38020000")


def noise(rng: random.Random, size: int, kinds: int) -> bytes:
    return bytes([rng.randrange(kinds) for _ in range(size)])


def round_trips() -> None:
    rng = random.Random(7)
    good = 0
    for size in [0, 1, 2, 100, 5000, 40000]:
        for kinds in [1, 4, 256]:
            data = noise(rng, size, kinds)
            for level in [-1, 0, 1, 5, 9]:
                for wbits in [15, 9, -15, 31]:
                    packed = zlib.compress(data, level=level, wbits=wbits)
                    good += zlib.decompress(packed, wbits=wbits, bufsize=rng.randrange(3000)) == data
            for strategy in [zlib.Z_DEFAULT_STRATEGY, zlib.Z_FILTERED, zlib.Z_HUFFMAN_ONLY, zlib.Z_RLE, zlib.Z_FIXED]:
                c = zlib.compressobj(6, zlib.DEFLATED, 12, rng.randrange(1, 10), strategy)
                good += zlib.decompress(c.compress(data) + c.flush()) == data
    print("round trips", good)


def pieces() -> None:
    rng = random.Random(8)
    good = 0
    for turn in range(60):
        data = noise(rng, rng.randrange(1, 9000), rng.choice([2, 30, 256]))
        c = zlib.compressobj(rng.randrange(10))
        packed = b""
        at = 0
        while at < len(data):
            step = rng.randrange(1, 1500)
            packed += c.compress(data[at:at + step])
            if rng.random() < 0.2:
                packed += c.flush(rng.choice([zlib.Z_SYNC_FLUSH, zlib.Z_FULL_FLUSH, zlib.Z_NO_FLUSH]))
            at += step
        packed += c.flush()
        d = zlib.decompressobj()
        out = b""
        at = 0
        limit = rng.randrange(1, 700)
        while not d.eof:
            step = rng.randrange(1, 400)
            part = d.decompress(d.unconsumed_tail + packed[at:at + step], limit)
            at += step
            good += len(part) <= limit
            out += part
            if at > len(packed) + 100000:
                break
        good += 1000 if out == data and d.unused_data == b"" and d.unconsumed_tail == b"" else 0
    print("pieces", good >= 60000)


def outcome(data: bytes, wbits: int) -> str:
    try:
        return str(zlib.crc32(zlib.decompress(data, wbits)))
    except zlib.error as e:
        return str(e)


def damaged() -> None:
    rng = random.Random(9)
    for stream, wbits in [(STREAM, 15), (RAW, -15), (GZIP, 31), (GZIP, 47)]:
        print(outcome(stream, wbits), outcome(stream + b"more", wbits))
        for _ in range(25):
            bad = bytearray(stream)
            for _ in range(rng.randrange(1, 3)):
                bad[rng.randrange(len(bad))] ^= 1 << rng.randrange(8)
            print(outcome(bytes(bad), wbits))
        for cut in [0, 1, 2, 10, len(stream) // 2, len(stream) - 1]:
            print(cut < len(stream), outcome(stream[:cut], wbits))
    for _ in range(20):
        print(outcome(noise(rng, 30, 256), rng.choice([15, -15, 31, 47])))


def objects() -> None:
    d = zlib.decompressobj()
    first = d.decompress(STREAM + b"tail", 100)
    print(first == TEXT[:100], d.eof, len(d.unconsumed_tail) > 4, d.unused_data)
    e = d.copy()
    rest = d.decompress(d.unconsumed_tail)
    print(first + rest == TEXT, d.eof, d.unconsumed_tail, d.unused_data)
    print(e.eof, first + e.flush() == TEXT, e.eof, e.unconsumed_tail, e.unused_data)
    print(d.decompress(b" and more"), d.unused_data, d.flush(), d.unused_data)
    d = zlib.decompressobj()
    print(d.decompress(STREAM[:-6]) == TEXT[:0], d.eof, d.flush(10)[:9], d.eof)

    c = zlib.compressobj()
    head = c.compress(TEXT)
    other = c.copy()
    a = head + c.compress(b"one") + c.flush()
    b = head + other.compress(b"two") + other.flush()
    print(zlib.decompress(a) == TEXT + b"one", zlib.decompress(b) == TEXT + b"two")
    for again in range(3):
        try:
            if again == 0:
                c.compress(b"x")
            elif again == 1:
                c.flush()
            else:
                c.copy()
        except (zlib.error, ValueError) as err:
            print(type(err).__name__, err)

    words = b"typed subset of Python to C++"
    for wbits in [15, -15]:
        c = zlib.compressobj(wbits=wbits, zdict=words)
        packed = c.compress(TEXT) + c.flush()
        print(zlib.decompressobj(wbits, words).decompress(packed) == TEXT, zlib.decompressobj(wbits, zdict=words).copy().decompress(packed) == TEXT)
        for zdict in [b"other words"]:
            try:
                print(zlib.decompressobj(wbits, zdict).decompress(packed) == TEXT)
            except zlib.error as err:
                print(str(err)[:40] if wbits > 0 else "raw")
    # what a call that failed keeps of its input
    c = zlib.compressobj(zdict=words)
    packed = c.compress(TEXT) + c.flush()
    wrong = zlib.decompressobj(zdict=b"other words")
    for data in (packed, b"\0" * 9):
        try:
            wrong.decompress(data)
        except zlib.error:
            print(wrong.unconsumed_tail, wrong.unused_data, wrong.eof)


def errors() -> None:
    for turn in range(17):
        try:
            if turn == 0:
                zlib.compress(b"a", 10)
            elif turn == 1:
                zlib.compress(b"a", 2**31)
            elif turn == 2:
                zlib.compress(b"a", wbits=3)
            elif turn == 3:
                zlib.decompress(STREAM, bufsize=-1)
            elif turn == 4:
                zlib.decompress(STREAM, bufsize=2**70)
            elif turn == 5:
                zlib.decompress(STREAM, wbits=99)
            elif turn == 6:
                zlib.compressobj(level=99)
            elif turn == 7:
                zlib.compressobj(method=3)
            elif turn == 8:
                zlib.compressobj(memLevel=0)
            elif turn == 9:
                zlib.compressobj(strategy=77)
            elif turn == 10:
                zlib.decompressobj(wbits=-99)
            elif turn == 11:
                zlib.decompressobj().decompress(STREAM, -1)
            elif turn == 12:
                zlib.decompressobj().decompress(STREAM, 2**64)
            elif turn == 13:
                zlib.decompressobj().flush(0)
            elif turn == 14:
                zlib.compressobj().flush(99)
            elif turn == 15:
                zlib.compressobj().flush(-2**40)
            else:
                zlib.decompressobj().decompress(b"nonsense")
            print(turn, "no error")
        except (zlib.error, ValueError, OverflowError) as err:
            print(turn, type(err).__name__, err)


def checksums() -> None:
    rng = random.Random(10)
    for size in [0, 1, 5, 4000, 70000]:
        data = noise(rng, size, 256)
        half = size // 2
        print(zlib.crc32(data), zlib.adler32(data), zlib.crc32(data, 12345), zlib.adler32(data, 12345))
        print(zlib.crc32(data[half:], zlib.crc32(data[:half])) == zlib.crc32(data),
              zlib.adler32(data[half:], zlib.adler32(data[:half])) == zlib.adler32(data))
    print(zlib.crc32(b"ab", -1), zlib.crc32(b"ab", 2**70 + 5), zlib.adler32(b"ab", -1))


def many() -> None:
    # streams dropped unfinished: their memory of C's heap goes with them
    total = 0
    for n in range(3000):
        c = zlib.compressobj()
        total += len(c.compress(b"dropped")) >= 0
        d = zlib.decompressobj()
        d.decompress(STREAM, 10)
        total += not d.eof
    print("many", total)


round_trips()
pieces()
damaged()
objects()
errors()
checksums()
many()
print(zlib.MAX_WBITS, zlib.DEF_BUF_SIZE, zlib.Z_BEST_COMPRESSION, zlib.ZLIB_VERSION != "", zlib.ZLIB_RUNTIME_VERSION != "")

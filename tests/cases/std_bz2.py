# bz2 against CPython: levels, pieces, max_length, several streams, damaged and cut data. (bzip2's bytes are the same
# from every 1.0 version.)
import bz2
import random


def tried(data: bytes) -> str:
    try:
        return f"{len(bz2.decompress(data))} bytes"
    except (OSError, ValueError) as e:
        return f"{type(e).__name__} {e}"


def main() -> None:
    rng = random.Random(11)
    text = b"some text, some more text\n" * 400
    noise = bytes([rng.randrange(256) for _ in range(30000)])
    for data in (b"", b"a", text, noise, b"\0" * 200000):
        for level in (1, 5, 9):
            packed = bz2.compress(data, level)
            print(len(data), level, len(packed), packed[:10], bz2.decompress(packed) == data)
        # in pieces
        c = bz2.BZ2Compressor()
        out = b"".join([c.compress(data[at:at + 7001]) for at in range(0, len(data), 7001)]) + c.flush()
        d = bz2.BZ2Decompressor()
        got = b""
        for at in range(0, len(out), 101):
            got += d.decompress(out[at:at + 101])
        print(out == bz2.compress(data), got == data, d.eof, d.needs_input, d.unused_data)
    packed = bz2.compress(text)
    d = bz2.BZ2Decompressor()
    steps: list[str] = []
    got = d.decompress(packed + b"after", 1000)
    while not d.eof:
        steps.append(f"{len(got)} {d.needs_input}")
        got += d.decompress(b"", 3000)
    print(steps, got == text, d.unused_data, d.needs_input)
    d = bz2.BZ2Decompressor()
    print(d.decompress(packed[:20], 0), d.decompress(packed[20:], 0), d.needs_input, d.decompress(b"") == text, d.eof)
    print(bz2.decompress(b""), bz2.decompress(packed + packed) == text * 2, bz2.decompress(packed + b"no stream") == text)
    print(tried(b"no stream"), tried(packed[:-1]), tried(packed[:30]), tried(b"BZ"), tried(b"BZh9"))
    for at in (0, 3, 6, 12, 40, len(packed) - 1):
        print(at, tried(packed[:at] + bytes([packed[at] ^ 64]) + packed[at + 1:]))
    for turn in range(7):
        c = bz2.BZ2Compressor(1)
        d = bz2.BZ2Decompressor()
        try:
            if turn == 0:
                bz2.compress(b"", 0)
            elif turn == 1:
                bz2.BZ2Compressor(10)
            elif turn == 2:
                c.flush()
                c.flush()
            elif turn == 3:
                c.flush()
                c.compress(b"x")
            elif turn == 4:
                d.decompress(packed)
                d.decompress(b"")
            elif turn == 5:
                try:
                    d.decompress(b"no stream")
                except OSError as e:
                    print(e, d.needs_input, d.eof)
                d.decompress(packed)
            else:
                d.decompress(packed, 2**63)
            print("no error")
        except (ValueError, EOFError, OverflowError) as e:
            print(turn, type(e).__name__, e)


main()

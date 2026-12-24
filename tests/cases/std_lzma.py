# lzma against CPython: containers, checks, presets, chains of filters, pieces, max_length, limits of memory, damaged
# and cut data. (liblzma does not promise the same bytes from every version: what it packs is not printed.)
import lzma
import random
from typing import Any


def tried(data: bytes, format: int = lzma.FORMAT_AUTO, memlimit: int | None = None) -> str:
    try:
        return f"{len(lzma.decompress(data, format, memlimit))} bytes"
    except (lzma.LZMAError, ValueError, OverflowError) as e:
        return f"{type(e).__name__} {e}"


def chain(filters: list[Any] | None, format: int = lzma.FORMAT_RAW) -> str:
    try:
        c = lzma.LZMACompressor(format, filters=filters)
        packed = c.compress(b"0123456789" * 90) + c.flush()
        if format == lzma.FORMAT_RAW:
            back = lzma.decompress(packed, format, filters=filters)
        else:
            back = lzma.decompress(packed)
        return f"{len(back)} {back[-11:]!r}"
    except (lzma.LZMAError, ValueError, OverflowError, TypeError) as e:
        return f"{type(e).__name__} {e}"


def main() -> None:
    rng = random.Random(12)
    text = b"some text, some more text\n" * 400
    noise = bytes([rng.randrange(256) for _ in range(6000)])
    for data in (b"", b"a", text, noise, b"\0" * 100000):
        for format, check in ((lzma.FORMAT_XZ, -1), (lzma.FORMAT_XZ, lzma.CHECK_NONE), (lzma.FORMAT_XZ, lzma.CHECK_CRC32),
                              (lzma.FORMAT_XZ, lzma.CHECK_SHA256), (lzma.FORMAT_ALONE, -1)):
            c = lzma.LZMACompressor(format, check, 0)
            packed = b"".join([c.compress(data[at:at + 7001]) for at in range(0, len(data), 7001)]) + c.flush()
            d = lzma.LZMADecompressor()
            first = d.check
            got = b""
            for at in range(0, len(packed), 401):
                got += d.decompress(packed[at:at + 401])
            print(len(data), format, check, got == data, first, d.check, d.eof, d.needs_input, d.unused_data)
            if format == lzma.FORMAT_XZ:
                print(packed[:6], packed[-2:])
        for preset in (1, 4, 6 | lzma.PRESET_EXTREME):
            print(preset, lzma.decompress(lzma.compress(data, preset=preset)) == data)
    packed = lzma.compress(text)
    d = lzma.LZMADecompressor()
    steps: list[str] = []
    got = d.decompress(packed + b"after", 1000)
    while not d.eof:
        steps.append(f"{len(got)} {d.needs_input}")
        got += d.decompress(b"", 3000)
    print(steps, got == text, d.unused_data, d.needs_input)
    d = lzma.LZMADecompressor()
    print(d.decompress(packed[:20], 0), d.decompress(packed[20:], 0), d.needs_input, d.decompress(b"") == text, d.eof)
    print(lzma.decompress(packed + packed) == text * 2, lzma.decompress(packed + b"no stream at all") == text)
    print(tried(b""), tried(b"no stream at all"), tried(packed[:-1]), tried(packed[:30]), tried(b"\xfd7zXZ"), sep="\n")
    print(tried(packed, lzma.FORMAT_ALONE), tried(packed, lzma.FORMAT_XZ, 1000), tried(packed, 9), tried(packed, lzma.FORMAT_RAW),
          tried(packed, lzma.FORMAT_XZ, -1), tried(packed, lzma.FORMAT_RAW, 9), sep="\n")
    for at in (0, 3, 6, 12, 40, len(packed) - 1):
        print(at, tried(packed[:at] + bytes([packed[at] ^ 64]) + packed[at + 1:]))
    # what another program packed: `printf hello | xz`, and `| xz --format=lzma`
    print(lzma.decompress(bytes.fromhex(HELLO_XZ)), lzma.decompress(bytes.fromhex(HELLO_ALONE)))

    lzma2: dict[str, Any] = {"id": lzma.FILTER_LZMA2, "preset": 1}
    specs: list[list[Any]] = [
        [lzma2], [{"id": lzma.FILTER_LZMA1, "dict_size": 4096, "lc": 0, "lp": 2, "pb": 0, "mode": lzma.MODE_FAST, "nice_len": 20,
                   "mf": lzma.MF_HC4, "depth": 7}],
        [{"id": lzma.FILTER_DELTA, "dist": 10}, lzma2], [{"id": lzma.FILTER_X86}, {"id": lzma.FILTER_DELTA}, lzma2],
        [{"id": lzma.FILTER_ARM, "start_offset": 16}, lzma2],
        [], [lzma2, lzma2, lzma2, lzma2, lzma2], [lzma2, lzma2], [{"id": lzma.FILTER_DELTA}], [3], [{}], [{"id": 99}], [{"id": "3"}], [{"id": -1}],
        [{"id": 33, "preset": 10}], [{"id": 33, "preset": -1}], [{"id": 33, "preset": 2**32}], [{"id": 33, "preset": "a"}],
        [{"id": 33, "lc": -1}], [{"id": 33, "lc": 9}], [{"id": 33, "level": 1}], [{"id": 33, "preset": 10, "level": 1}],
        [{"id": 3, "dist": 0}, lzma2], [{"id": 3, "dist": "a"}, lzma2], [{"id": 3, "preset": 1}, lzma2], [{"id": 7, "start_offset": 3}, lzma2],
        [{"id": 7, "dist": 3}, lzma2]]
    print(chain(None), chain(None, lzma.FORMAT_XZ))
    for spec in specs:
        print(chain(spec), "|", chain(spec, lzma.FORMAT_XZ), "|", chain(spec, lzma.FORMAT_ALONE))
    print([check for check in range(17) if lzma.is_check_supported(check)])

    for turn in range(12):
        c = lzma.LZMACompressor(preset=0)
        d = lzma.LZMADecompressor()
        try:
            if turn == 0:
                lzma.compress(b"", preset=10)
            elif turn == 1:
                lzma.compress(b"", lzma.FORMAT_ALONE, preset=10)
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
                    d.decompress(b"no stream at all")
                except lzma.LZMAError as e:
                    print(e, d.needs_input, d.eof, d.check)
                d.decompress(packed)
            elif turn == 6:
                lzma.compress(b"", lzma.FORMAT_ALONE, lzma.CHECK_CRC32)
            elif turn == 7:
                lzma.compress(b"", lzma.FORMAT_AUTO)
            elif turn == 8:
                lzma.compress(b"", preset=1, filters=[lzma2])
            elif turn == 9:
                lzma.compress(b"", check=99)
            elif turn == 10:
                lzma.decompress(b"", lzma.FORMAT_XZ, filters=[lzma2])
            else:
                lzma.compress(b"", 2**40)
            print("no error")
        except (lzma.LZMAError, ValueError, EOFError, OverflowError) as e:
            # (the text of an OverflowError is by the size of the platform's C long)
            print(turn, type(e).__name__, "" if isinstance(e, OverflowError) else str(e))


HELLO_XZ = "fd377a585a000004e6d6b4460200210116000000742fe5a301000468656c6c6f00000000b137b9dbe5da1e9b00011d05b82d80af1fb6f37d010000000004595a"
HELLO_ALONE = "5d00008000ffffffffffffffff00341949ee8e6821ffffffb9e00000"

main()

# compression.zstd against CPython: levels, parameters, pieces, flushes, max_length, dictionaries, frames, damaged and
# cut data. (libzstd does not promise the same bytes from every version: what it packs is not printed.)
import random
from typing import Any

from compression import zstd
from compression.zstd import CompressionParameter, DecompressionParameter, Strategy, ZstdCompressor, ZstdDecompressor, ZstdDict, ZstdError


def tried(data: bytes) -> str:
    try:
        return f"{len(zstd.decompress(data))} bytes"
    except ZstdError as e:
        return f"{type(e).__name__} {e}"


def options(given: dict[int, int]) -> None:
    numbers = [(k + 0, v + 0) for k, v in given.items()]   # (not the Enum's members, which CPython's dict keeps)
    try:
        packed = zstd.compress(b"0123456789" * 90, options=given)
        info = zstd.get_frame_info(packed)
        print(numbers, len(zstd.decompress(packed)), info, zstd.get_frame_size(packed) == len(packed))
    except (ZstdError, ValueError, OverflowError) as e:
        print(numbers, type(e).__name__, e)


def dictionaries(rng: random.Random) -> None:
    words = [b"alpha", b"beta", b"gamma", b"delta", b"epsilon", b"zeta", b"eta", b"theta"]
    samples = [b" ".join([rng.choice(words) for _ in range(30)]) + str(i).encode() for i in range(400)]
    trained = zstd.train_dict(samples, 2000)
    print(0 < len(trained) <= 2000, trained.dict_id != 0, len(trained.dict_content) == len(trained), repr(trained).startswith("<ZstdDict dict_id="))
    data = samples[7]
    plain = len(zstd.compress(data))
    for turn in range(3):
        if turn == 0:
            packed = zstd.compress(data, zstd_dict=trained)
            back = zstd.decompress(packed, trained)
        elif turn == 1:
            packed = zstd.compress(data, 5, zstd_dict=trained.as_digested_dict)
            back = zstd.decompress(packed, trained.as_undigested_dict)
        else:
            packed = zstd.compress(data, zstd_dict=trained.as_undigested_dict)
            back = zstd.decompress(packed, trained.as_digested_dict)
        print(turn, len(packed) < plain, back == data, zstd.get_frame_info(packed).dictionary_id == trained.dict_id)
        print(tried(packed))
    raw = ZstdDict(data, is_raw=True)
    print(repr(raw), len(raw), raw.dict_id, raw.dict_content == data)
    packed = zstd.compress(data, zstd_dict=raw.as_prefix)
    print(len(packed) < plain, zstd.decompress(packed, raw.as_prefix) == data)
    final = zstd.finalize_dict(raw, samples, 1000, 3)
    print(final.dict_id != 0, zstd.decompress(zstd.compress(data, zstd_dict=final), final) == data)
    c = ZstdCompressor(zstd_dict=trained)
    for i in range(3):
        packed = c.compress(samples[i], ZstdCompressor.FLUSH_FRAME)
        print(zstd.decompress(packed, trained) == samples[i])
    for turn in range(6):
        try:
            if turn == 0:
                ZstdDict(b"1234567")
            elif turn == 1:
                ZstdDict(b"12345678")
            elif turn == 2:
                zstd.train_dict([], 100)
            elif turn == 3:
                zstd.train_dict(samples, 0)
            elif turn == 4:
                zstd.train_dict([b"a", b"b"], 100)
            else:
                zstd.finalize_dict(raw, [b"", b""], 100, 1)
            print("no error")
        except (ZstdError, ValueError) as e:
            print(turn, type(e).__name__, e)


def main() -> None:
    rng = random.Random(13)
    text = b"some text, some more text\n" * 400
    noise = bytes([rng.randrange(256) for _ in range(6000)])
    print(zstd.COMPRESSION_LEVEL_DEFAULT, zstd.zstd_version == f"{zstd.zstd_version_info[0]}.{zstd.zstd_version_info[1]}.{zstd.zstd_version_info[2]}")
    for data in (b"", b"a", text, noise, b"\0" * 100000):
        for level in (-5, 0, 1, 12):
            packed = zstd.compress(data, level)
            print(len(data), level, packed[:4], zstd.decompress(packed) == data, zstd.get_frame_info(packed), zstd.get_frame_size(packed) == len(packed))
        c = ZstdCompressor()
        packed = b"".join([c.compress(data[at:at + 7001]) for at in range(0, len(data), 7001)])
        first = c.last_mode
        packed += c.flush(ZstdCompressor.FLUSH_BLOCK)
        d = ZstdDecompressor()
        got = d.decompress(packed)
        print(first, c.last_mode, got == data, d.eof, d.needs_input)
        packed += c.flush()
        d = ZstdDecompressor()
        got = b""
        for at in range(0, len(packed), 401):
            got += d.decompress(packed[at:at + 401])
        print(got == data, d.eof, d.needs_input, d.unused_data, c.last_mode, zstd.get_frame_info(packed))
    packed = zstd.compress(text)
    d = ZstdDecompressor()
    steps: list[str] = []
    got = d.decompress(packed + b"after", 1000)
    while not d.eof:
        steps.append(f"{len(got)} {d.needs_input}")
        got += d.decompress(b"", 3000)
    print(steps, got == text, d.unused_data, d.needs_input)
    d = ZstdDecompressor()
    print(d.decompress(packed[:20], 0), d.decompress(packed[20:], 0), d.needs_input, d.decompress(b"") == text, d.eof)
    print(zstd.decompress(packed + packed) == text * 2)
    print(tried(b""), tried(b"no stream at all"), tried(packed[:-1]), tried(packed[:3]), tried(packed + b"no stream"), sep="\n")
    for at in (0, 3):
        print(at, tried(packed[:at] + bytes([packed[at] ^ 64]) + packed[at + 1:]))
    # a frame written by hand: one raw block, no checksum
    print(zstd.decompress(bytes.fromhex("28b52ffd200529000068656c6c6f")))

    for given in ({100: 5, 201: 1}, {100: 100}, {101: 10, 107: 9}, {102: 5}, {200: 0}, {202: 0}, {999: 1}, {100: 2**40}, {2**40: 1}, {160: 1, 164: 4}):
        options(given)
    options({CompressionParameter.compression_level: 10, CompressionParameter.strategy: Strategy.btopt})
    for p in (CompressionParameter.hash_log, CompressionParameter.strategy, CompressionParameter.checksum_flag, CompressionParameter.min_match):
        print(p.name, p.value, p.bounds())
    print(DecompressionParameter.window_log_max.bounds()[0], [s.name for s in Strategy])
    dictionaries(rng)

    small: dict[int, int] = {DecompressionParameter.window_log_max: 10}
    big = zstd.compress(noise + noise, options={CompressionParameter.window_log: 14, CompressionParameter.content_size_flag: 0})
    wrong: Any = 3
    for turn in range(14):
        c = ZstdCompressor()
        d = ZstdDecompressor()
        try:
            if turn == 0:
                zstd.compress(b"", 100)
            elif turn == 1:
                zstd.compress(b"", 2**40)
            elif turn == 2:
                print(len(c.flush()) > 0, len(c.flush()) > 0)
            elif turn == 3:
                c.set_pledged_input_size(2**62)
                c.flush()
            elif turn == 4:
                d.decompress(packed)
                d.decompress(b"")
            elif turn == 5:
                try:
                    d.decompress(b"no stream at all")
                except ZstdError as e:
                    print(e, d.needs_input, d.eof)
                print(d.decompress(packed) == text)
            elif turn == 6:
                c.set_pledged_input_size(5)
                print(zstd.get_frame_info(c.compress(b"hello") + c.flush()))
            elif turn == 7:
                c.set_pledged_input_size(5)
                c.compress(b"hell", ZstdCompressor.FLUSH_FRAME)
            elif turn == 8:
                c.compress(b"x")
                c.set_pledged_input_size(None)
            elif turn == 9:
                c.set_pledged_input_size(-1)
            elif turn == 10:
                zstd.compress(b"", 1, {100: 1})
            elif turn == 11:
                zstd.compress(b"", zstd_dict=wrong)
            elif turn == 12:
                zstd.decompress(big, options=small)
            else:
                zstd.get_frame_size(packed[:-1])
            print("no error")
        except (ZstdError, ValueError, EOFError, TypeError) as e:
            print(turn, type(e).__name__, e)
    try:
        zstd.get_frame_info(b"no")
    except ZstdError as e:
        print(e)


main()

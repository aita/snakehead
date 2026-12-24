# SPDX-License-Identifier: MIT
"""zlib: a text in one call and in pieces, and what the pieces give back."""

from _zlib import ffi, lib


class ZlibError(Exception):
    pass


def check(code: int) -> None:
    if code not in (lib.Z_OK, lib.Z_STREAM_END):
        raise ZlibError(f"zlib error {code}")


def compress(data: bytes, level: int) -> bytes:
    size = ffi.new("uLongf *", lib.compressBound(len(data)))
    out = ffi.new("Bytef[]", size[0])
    check(lib.compress2(out, size, data, len(data), level))
    return ffi.buffer(out, size[0])[:]


def decompress(data: bytes, size: int) -> bytes:
    n = ffi.new("uLongf *", size)
    out = ffi.new("Bytef[]", size)
    check(lib.uncompress(out, n, data, len(data)))
    return bytes(ffi.buffer(out[0 : n[0]]))


def compress_pieces(pieces: list[bytes], room: int) -> bytes:
    """The pieces as one stream, written out `room` bytes at a time."""
    stream = ffi.new("z_stream *")
    check(lib.deflateInit_(stream, lib.Z_BEST_COMPRESSION, lib.zlibVersion(), ffi.sizeof("z_stream")))
    out = bytearray()
    buffer = ffi.new("Bytef[]", room)
    try:
        for i, piece in enumerate(pieces):
            held = ffi.from_buffer("Bytef[]", piece)  # (the stream has only its address)
            stream.next_in = held
            stream.avail_in = len(piece)
            flush = lib.Z_FINISH if i == len(pieces) - 1 else lib.Z_NO_FLUSH
            while True:
                stream.next_out = buffer
                stream.avail_out = room
                lib.deflate(stream, flush)
                out += ffi.buffer(buffer)[: room - stream.avail_out]
                if stream.avail_out != 0:
                    break
        print("in", stream.total_in, "out", stream.total_out)
    finally:
        lib.deflateEnd(stream)
    return bytes(out)


def main() -> None:
    text = b"the quick brown fox jumps over the lazy dog\n" * 200
    whole = compress(text, lib.Z_BEST_COMPRESSION)
    print(len(text), "bytes, crc", hex(lib.crc32(0, text, len(text))))
    print("smaller:", len(whole) < len(text) // 20, "the same back:", decompress(whole, len(text)) == text)
    pieces = [text[i : i + 1000] for i in range(0, len(text), 1000)]
    stream = compress_pieces(pieces, 16)
    print("pieces:", len(pieces), "the same back:", decompress(stream, len(text)) == text)
    try:
        decompress(whole, 10)
    except ZlibError as e:
        print(e)


if __name__ == "__main__":
    main()

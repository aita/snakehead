# hashlib and compression.zstd in a program whose ints stay within 64 bits: built with int = "native" too
# (their sources once held literals past 64 bits, so that importing them was an error there).
import hashlib
from compression import zstd


def main() -> None:
    print(hashlib.sha256(b"abc").hexdigest())
    for offset in [0, 281474976710655, 9223372036854775807]:
        print(hashlib.blake2b(b"abc", node_offset=offset, digest_size=12).hexdigest())
    try:
        hashlib.blake2s(node_offset=281474976710656)
    except OverflowError:
        print("node_offset is too large")
    data = b"abc" * 100
    z = zstd.ZstdCompressor()
    z.set_pledged_input_size(len(data))
    out = z.compress(data) + z.flush()
    print(zstd.decompress(out) == data, zstd.get_frame_info(out).decompressed_size)
    try:
        z.set_pledged_input_size(-1)
    except ValueError as e:
        print(e)


main()

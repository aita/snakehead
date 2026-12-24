"""gzip, bz2, lzma and compression.zstd of a program without files: their functions and objects of bytes"""

import bz2
import gzip
import lzma
from compression import zstd


def main() -> None:
    data = b"the same line\n" * 50
    print(gzip.decompress(gzip.compress(data, mtime=0)) == data)
    print(bz2.decompress(bz2.compress(data)) == data, bz2.BZ2Decompressor().needs_input)
    print(lzma.decompress(lzma.compress(data, preset=0)) == data, lzma.FORMAT_XZ)
    print(zstd.decompress(zstd.compress(data)) == data, zstd.CompressionParameter.checksum_flag.name)


if __name__ == "__main__":
    main()

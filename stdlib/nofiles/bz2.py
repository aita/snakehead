# SPDX-License-Identifier: MIT
"""Interface to the libbzip2 compression library.

Snakehead: of a build without files (one that runs under a host): the module without its file class and open()."""

from _bz2 import (
    BZ2Compressor, BZ2Decompressor, compress, decompress,
)

__all__ = [
    "BZ2Compressor", "BZ2Decompressor", "compress", "decompress",
]

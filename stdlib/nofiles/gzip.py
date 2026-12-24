# SPDX-License-Identifier: MIT
"""Functions that read and write gzipped data.

Snakehead: of a build without files (one that runs under a host): the module without its file class and open()."""

from _gzip import (
    BadGzipFile, compress, decompress,
)

__all__ = [
    "BadGzipFile", "compress", "decompress",
]

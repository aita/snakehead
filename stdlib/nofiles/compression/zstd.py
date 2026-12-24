# SPDX-License-Identifier: MIT
"""Python bindings to the Zstandard (zstd) compression library (RFC-8878).

Snakehead: of a build without files (one that runs under a host): the module without its file class and open()."""

from _zstd import (
    COMPRESSION_LEVEL_DEFAULT, CompressionParameter, DecompressionParameter, FrameInfo, Strategy,
    ZstdCompressor, ZstdDecompressor, ZstdDict, ZstdError, compress, decompress, finalize_dict,
    get_frame_info, get_frame_size, train_dict, zstd_version, zstd_version_info,
)

__all__ = [
    "COMPRESSION_LEVEL_DEFAULT", "compress", "CompressionParameter", "decompress",
    "DecompressionParameter", "finalize_dict", "FrameInfo", "get_frame_info", "Strategy", "train_dict",
    "get_frame_size", "zstd_version", "zstd_version_info", "ZstdCompressor", "ZstdDecompressor",
    "ZstdDict", "ZstdError",
]

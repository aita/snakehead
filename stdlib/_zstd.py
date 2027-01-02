# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
# mypy: disable-error-code="empty-body"
"""Python bindings to the Zstandard (zstd) compression library (RFC-8878).

Snakehead: over the C library libzstd itself, which snakehead build links into a program that imports this module
(docs/design/native-libs.md; runtime/native/zstd.cpp calls it). compression.zstd is this module, with its files
(compression/zstd.py) or without (nofiles/compression/zstd.py). Data is bytes (bytes(b) of a bytearray b). A parameter in options is its number: that a key is of
CompressionParameter for a compressor, and of DecompressionParameter for a decompressor, is not checked.

This is CPython 3.14's Lib/compression/zstd/__init__.py, and its Modules/_zstd in Python over functions of the runtime's.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the files in compression/zstd.py; the classes in Python.
"""

from collections.abc import Iterable
from enum import IntEnum
from typing import Any, ClassVar

from snakehead import cpp

__all__ = [
    # compression.zstd
    "COMPRESSION_LEVEL_DEFAULT",
    "compress",
    "CompressionParameter",
    "decompress",
    "DecompressionParameter",
    "finalize_dict",
    "FrameInfo",
    "get_frame_info",
    "Strategy",
    "train_dict",

    # _zstd
    "get_frame_size",
    "zstd_version",
    "zstd_version_info",
    "ZstdCompressor",
    "ZstdDecompressor",
    "ZstdDict",
    "ZstdError",
]


class ZstdError(Exception):
    """An error occurred in the zstd library."""


# The runtime's (runtime/include/snakehead/native.hpp). An Any is a stream or a dictionary, or the reply of a
# call: what it made and how it went.


@cpp("snakehead::zstd::failure", allocates=None)
def _failure(reply: Any) -> int: ...


@cpp("snakehead::zstd::message", allocates=None)
def _message(reply: Any) -> str: ...


@cpp("snakehead::zstd::data", allocates=None)
def _data(reply: Any) -> bytes: ...


@cpp("snakehead::zstd::ended", allocates=None)
def _ended(reply: Any) -> bool: ...


@cpp("snakehead::zstd::left", allocates=None)
def _left(reply: Any) -> int: ...


@cpp("snakehead::zstd::made", allocates=None)
def _made(reply: Any) -> Any: ...


@cpp("snakehead::zstd::version", raises=False, allocates="allocates a str")
def _version() -> str: ...


@cpp("snakehead::zstd::version_number", raises=False, allocates=None)
def _version_number() -> int: ...


@cpp("snakehead::zstd::default_level", raises=False, allocates=None)
def _default_level() -> int: ...


@cpp("snakehead::zstd::bound", raises=False, allocates="allocates a reply")
def _bound(key: int, compressing: bool, highest: bool) -> Any: ...


@cpp("snakehead::zstd::open_dict", raises=False, allocates="allocates a dictionary")
def _open_dict(content: bytes) -> Any: ...


@cpp("snakehead::zstd::open", raises=False, allocates="allocates a stream")
def _open(compressing: bool) -> Any: ...


@cpp("snakehead::zstd::set_parameter", waits=True, allocates="allocates a reply")
def _set_parameter(stream: Any, key: int, value: int) -> Any: ...


@cpp("snakehead::zstd::load_dict", waits=True, allocates="allocates a reply")
def _load_dict(stream: Any, dictionary: Any, how: int) -> Any: ...


@cpp("snakehead::zstd::pledge", waits=True, allocates="allocates a reply")
def _pledge(stream: Any, size: int) -> Any: ...


@cpp("snakehead::zstd::compress", waits=True, allocates="allocates bytes")
def _compress(stream: Any, data: bytes, mode: int) -> Any: ...


@cpp("snakehead::zstd::decompress", waits=True, allocates="allocates bytes")
def _decompress(stream: Any, data: bytes, max_length: int) -> Any: ...


@cpp("snakehead::zstd::train", raises=False, waits=True, allocates="allocates bytes")
def _train(samples: bytes, sizes: bytes, dict_size: int) -> Any: ...


@cpp("snakehead::zstd::finalize", raises=False, waits=True, allocates="allocates bytes")
def _finalize(content: bytes, samples: bytes, sizes: bytes, dict_size: int, level: int) -> Any: ...


@cpp("snakehead::zstd::frame_size", raises=False, allocates="allocates a reply")
def _frame_size(frame: bytes) -> Any: ...


@cpp("snakehead::zstd::frame_info", raises=False, allocates="allocates a reply")
def _frame_info(frame: bytes) -> Any: ...


def _raise(reply: Any) -> None:
    """raises what a call's reply says went wrong"""
    failure = _failure(reply)
    if failure == 1:
        raise ZstdError(_message(reply))
    if failure == 2:
        raise ValueError(_message(reply))
    if failure == 3:
        raise MemoryError()


zstd_version: str = _version()
"""Version number of the runtime zstd library as a string."""

zstd_version_info: tuple[int, int, int] = (_version_number() // 10000, _version_number() // 100 % 100, _version_number() % 100)
"""Version number of the runtime zstd library as a tuple of integers."""

COMPRESSION_LEVEL_DEFAULT: int = _default_level()
"""The default compression level for Zstandard, currently '3'."""


class FrameInfo:
    """Information about a Zstandard frame."""

    def __init__(self, decompressed_size: int | None, dictionary_id: int) -> None:
        self._snk_decompressed_size: int | None = decompressed_size
        self._snk_dictionary_id: int = dictionary_id

    @property
    def decompressed_size(self) -> int | None:
        return self._snk_decompressed_size

    @property
    def dictionary_id(self) -> int:
        return self._snk_dictionary_id

    def __repr__(self) -> str:
        return f"FrameInfo(decompressed_size={self._snk_decompressed_size}, dictionary_id={self._snk_dictionary_id})"


def get_frame_info(frame_buffer: bytes) -> FrameInfo:
    """Get Zstandard frame information from a frame header.

    *frame_buffer* is a bytes-like object. It should start from the
    beginning of a frame, and needs to include at least the frame header
    (6 to 18 bytes).

    The returned FrameInfo object has two attributes.
    'decompressed_size' is the size in bytes of the data in the frame when
    decompressed, or None when the decompressed size is unknown.
    'dictionary_id' is an int in the range (0, 2**32). The special value 0
    means that the dictionary ID was not recorded in the frame header,
    the frame may or may not need a dictionary to be decoded,
    and the ID of such a dictionary is not specified.
    """
    reply = _frame_info(frame_buffer)
    _raise(reply)
    size = _message(reply)
    return FrameInfo(int(size) if size else None, _left(reply))


def get_frame_size(frame_buffer: bytes) -> int:
    """Get the size of a Zstandard frame, including the header and optional checksum.

      frame_buffer
        A bytes-like object, it should start from the beginning of a frame,
        and contains at least one complete frame.
    """
    reply = _frame_size(frame_buffer)
    _raise(reply)
    return _left(reply)


class ZstdDict:
    """Represents a Zstandard dictionary.

      dict_content
        The content of a Zstandard dictionary as a bytes-like object.
      is_raw
        If true, perform no checks on *dict_content*, useful for some
        advanced cases. Otherwise, check that the content represents
        a Zstandard dictionary created by the zstd library or CLI.

    The dictionary can be used for compression or decompression, and can be
    shared by multiple ZstdCompressor or ZstdDecompressor objects.
    """

    def __init__(self, dict_content: bytes, /, *, is_raw: bool = False) -> None:
        if len(dict_content) < 8:
            raise ValueError("Zstandard dictionary content too short (must have at least eight bytes)")
        reply = _open_dict(dict_content)
        self._snk_dict: Any = _made(reply)
        self.dict_content: bytes = dict_content
        self.dict_id: int = _left(reply)
        if not is_raw and self.dict_id == 0:
            raise ValueError("invalid Zstandard dictionary")

    def __len__(self) -> int:
        return len(self.dict_content)

    def __repr__(self) -> str:
        return f"<ZstdDict dict_id={self.dict_id} dict_size={len(self.dict_content)}>"

    @property
    def as_digested_dict(self) -> tuple["ZstdDict", int]:
        """Load as a digested dictionary to compressor.

        Pass this attribute as zstd_dict argument:
        compress(dat, zstd_dict=zd.as_digested_dict)

        1. Some advanced compression parameters of compressor may be
           overridden by parameters of digested dictionary.
        2. ZstdDict has a digested dictionaries cache for each compression
           level.  It's faster when loading again a digested dictionary with
           the same compression level.
        3. No need to use this for decompression.
        """
        return (self, 0)

    @property
    def as_undigested_dict(self) -> tuple["ZstdDict", int]:
        """Load as an undigested dictionary to compressor.

        Pass this attribute as zstd_dict argument:
        compress(dat, zstd_dict=zd.as_undigested_dict)

        1. The advanced compression parameters of compressor will not be
           overridden.
        2. Loading an undigested dictionary is costly. If load an undigested
           dictionary multiple times, consider reusing a compressor object.
        3. No need to use this for decompression.
        """
        return (self, 1)

    @property
    def as_prefix(self) -> tuple["ZstdDict", int]:
        """Load as a prefix to compressor/decompressor.

        Pass this attribute as zstd_dict argument:
        compress(dat, zstd_dict=zd.as_prefix)

        1. Prefix is compatible with long distance matching, while
           dictionary is not.
        2. It only works for the first frame, then the
           compressor/decompressor will return to no prefix state.
        3. When decompressing, must use the same prefix as when compressing.
        """
        return (self, 2)


def _samples(samples: Iterable[bytes], empty: str) -> tuple[bytes, bytes]:
    """all the samples, and the size of each, as the runtime takes them"""
    each = [sample for sample in samples]
    chunks = b"".join(each)
    if not chunks:
        raise ValueError(empty)
    return chunks, b"".join([len(sample).to_bytes(8, "little") for sample in each])


def train_dict(samples: Iterable[bytes], dict_size: int) -> ZstdDict:
    """Return a ZstdDict representing a trained Zstandard dictionary.

    *samples* is an iterable of samples, where a sample is a bytes-like
    object representing a file.

    *dict_size* is the dictionary's maximum size, in bytes.
    """
    chunks, sizes = _samples(samples, "samples contained no data; can't train dictionary.")
    if _c_size(dict_size) <= 0:
        raise ValueError("dict_size argument should be positive number.")
    reply = _train(chunks, sizes, dict_size)
    _raise(reply)
    return ZstdDict(_data(reply))


def finalize_dict(zstd_dict: ZstdDict, /, samples: Iterable[bytes], dict_size: int, level: int) -> ZstdDict:
    """Return a ZstdDict representing a finalized Zstandard dictionary.

    Given a custom content as a basis for dictionary, and a set of samples,
    finalize *zstd_dict* by adding headers and statistics according to the
    Zstandard dictionary format.

    You may compose an effective dictionary content by hand, which is used
    as basis dictionary, and use some samples to finalize a dictionary.  The
    basis dictionary may be a "raw content" dictionary.  See *is_raw* in
    ZstdDict.

    *samples* is an iterable of samples, where a sample is a bytes-like
    object representing a file.
    *dict_size* is the dictionary's maximum size, in bytes.
    *level* is the expected compression level. The statistics for each
    compression level differ, so tuning the dictionary to the compression
    level can provide improvements.
    """
    chunks, sizes = _samples(samples, "The samples are empty content, can't finalize the dictionary.")
    if _c_size(dict_size) <= 0:
        raise ValueError("dict_size argument should be positive number.")
    reply = _finalize(zstd_dict.dict_content, chunks, sizes, dict_size, _c_int(level))
    _raise(reply)
    return ZstdDict(_data(reply))


class CompressionParameter(IntEnum):
    """Compression parameters."""

    compression_level = 100
    window_log = 101
    hash_log = 102
    chain_log = 103
    search_log = 104
    min_match = 105
    target_length = 106
    strategy = 107

    enable_long_distance_matching = 160
    ldm_hash_log = 161
    ldm_min_match = 162
    ldm_bucket_size_log = 163
    ldm_hash_rate_log = 164

    content_size_flag = 200
    checksum_flag = 201
    dict_id_flag = 202

    nb_workers = 400
    job_size = 401
    overlap_log = 402

    def bounds(self) -> tuple[int, int]:
        """Return the (lower, upper) int bounds of a compression parameter.

        Both the lower and upper bounds are inclusive.
        """
        return _bounds(self.value, True)


class DecompressionParameter(IntEnum):
    """Decompression parameters."""

    window_log_max = 100

    def bounds(self) -> tuple[int, int]:
        """Return the (lower, upper) int bounds of a decompression parameter.

        Both the lower and upper bounds are inclusive.
        """
        return _bounds(self.value, False)


class Strategy(IntEnum):
    """Compression strategies, listed from fastest to strongest.

    Note that new strategies might be added in the future.
    Only the order (from fast to strong) is guaranteed,
    the numeric value might change.
    """

    fast = 1
    dfast = 2
    greedy = 3
    lazy = 4
    lazy2 = 5
    btlazy2 = 6
    btopt = 7
    btultra = 8
    btultra2 = 9


def _bounds(parameter: int, compressing: bool) -> tuple[int, int]:
    lowest = _bound(parameter, compressing, False)
    _raise(lowest)
    return _left(lowest), _left(_bound(parameter, compressing, True))


def _c_size(value: int) -> int:
    if value > 9223372036854775807 or value < -9223372036854775808:
        raise OverflowError("Python int too large to convert to C ssize_t")
    return value


def _c_int(value: int) -> int:
    if not -2147483648 <= value <= 2147483647:
        raise OverflowError("Python int too large to convert to C int")
    return value


def _set_options(stream: Any, options: dict[int, int]) -> None:
    for key, value in options.items():
        _raise(_set_parameter(stream, _c_int(key), _c_int(value)))


def _set_dict(stream: Any, zstd_dict: Any, how: int) -> None:
    given = zstd_dict
    if isinstance(zstd_dict, tuple) and len(zstd_dict) == 2 and zstd_dict[1] in (0, 1, 2):
        given = zstd_dict[0]
        how = zstd_dict[1]
    if not isinstance(given, ZstdDict):
        raise TypeError("zstd_dict argument should be a ZstdDict object.")
    _raise(_load_dict(stream, given._snk_dict, how))


class ZstdCompressor:
    """Create a compressor object for compressing data incrementally.

      level
        The compression level to use. Defaults to COMPRESSION_LEVEL_DEFAULT.
      options
        A dict object that contains advanced compression parameters.
      zstd_dict
        A ZstdDict object, a pre-trained Zstandard dictionary.

    Thread-safe at method level.  For one-shot compression, use the
    compress() function instead.
    """

    CONTINUE: ClassVar[int] = 0
    FLUSH_BLOCK: ClassVar[int] = 1
    FLUSH_FRAME: ClassVar[int] = 2

    def __init__(self, level: int | None = None, options: dict[int, int] | None = None, zstd_dict: Any = None) -> None:
        if level is not None and options is not None:
            raise TypeError("Only one of level or options should be used.")
        reply = _open(True)
        _raise(reply)
        self._snk_stream: Any = _made(reply)
        self.last_mode: int = 2
        if level is not None:
            if not -2147483648 <= level <= 2147483647:
                lowest, highest = _bounds(100, True)
                raise ValueError(f"illegal compression level; the valid range is [{lowest}, {highest}]")
            _raise(_set_parameter(self._snk_stream, 100, level))
        if options is not None:
            _set_options(self._snk_stream, options)
        if zstd_dict is not None:
            _set_dict(self._snk_stream, zstd_dict, 1)

    def _snk_run(self, data: bytes, mode: int) -> bytes:
        reply = _compress(self._snk_stream, data, mode)
        self.last_mode = mode if _failure(reply) == 0 else 2
        _raise(reply)
        return _data(reply)

    def compress(self, data: bytes, mode: int = 0) -> bytes:
        """Provide data to the compressor object.

          mode
            Can be these 3 values ZstdCompressor.CONTINUE,
            ZstdCompressor.FLUSH_BLOCK, ZstdCompressor.FLUSH_FRAME

        Return a chunk of compressed data if possible, or b'' otherwise.
        When you have finished providing data to the compressor, call the
        flush() method to finish the compression process.
        """
        if not 0 <= mode <= 2:
            raise ValueError("mode argument wrong value, it should be one of ZstdCompressor.CONTINUE, "
                             "ZstdCompressor.FLUSH_BLOCK, ZstdCompressor.FLUSH_FRAME.")
        return self._snk_run(data, mode)

    def flush(self, mode: int = 2) -> bytes:
        """Finish the compression process.

          mode
            Can be these 2 values ZstdCompressor.FLUSH_FRAME,
            ZstdCompressor.FLUSH_BLOCK

        Flush any remaining data left in internal buffers.  Since Zstandard
        data consists of one or more independent frames, the compressor
        object can still be used after this method is called.
        """
        if not 1 <= mode <= 2:
            raise ValueError("mode argument wrong value, it should be ZstdCompressor.FLUSH_FRAME or "
                             "ZstdCompressor.FLUSH_BLOCK.")
        return self._snk_run(b"", mode)

    def set_pledged_input_size(self, size: int | None, /) -> None:
        """Set the uncompressed content size to be written into the frame header.

          size
            The size of the uncompressed data to be provided to the compressor.

        This method can be used to ensure the header of the frame about to
        be written includes the size of the data, unless the
        CompressionParameter.content_size_flag is set to False.
        If last_mode != FLUSH_FRAME, then a RuntimeError is raised.

        It is important to ensure that the pledged data size matches the
        actual data size.  If they do not match the compressed output data
        may be corrupted and the final chunk written may be lost.
        """
        if size is not None and (size < 0 or ((size >> 1) + 1) >> 63 > 0):   # (>= 2**64 - 2)
            raise ValueError("size argument should be a positive int less than 18446744073709551614")
        if self.last_mode != 2:
            raise ValueError("set_pledged_input_size() method must be called when last_mode == FLUSH_FRAME")
        _raise(_pledge(self._snk_stream, -1 if size is None else size))


class ZstdDecompressor:
    """Create a decompressor object for decompressing data incrementally.

      zstd_dict
        A ZstdDict object, a pre-trained Zstandard dictionary.
      options
        A dict object that contains advanced decompression parameters.

    Thread-safe at method level.  For one-shot decompression, use the
    decompress() function instead.
    """

    def __init__(self, zstd_dict: Any = None, options: dict[int, int] | None = None) -> None:
        reply = _open(False)
        _raise(reply)
        self._snk_stream: Any = _made(reply)
        self._snk_input: bytes = b""
        self.eof: bool = False
        self.needs_input: bool = True
        self.unused_data: bytes = b""
        if zstd_dict is not None:
            _set_dict(self._snk_stream, zstd_dict, 0)
        if options is not None:
            _set_options(self._snk_stream, options)

    def decompress(self, data: bytes, max_length: int = -1) -> bytes:
        """Decompress *data*, returning uncompressed bytes if possible, or b'' otherwise.

          data
            A bytes-like object, Zstandard data to be decompressed.
          max_length
            Maximum size of returned data. When it is negative, the size of
            output buffer is unlimited. When it is nonnegative, returns at
            most max_length bytes of decompressed data.

        If *max_length* is nonnegative, returns at most *max_length* bytes
        of decompressed data.  If this limit is reached and further output
        can be produced, *self.needs_input* will be set to ``False``.  In
        this case, the next call to *decompress()* may provide *data* as b''
        to obtain more of the output.

        If all of the input data was decompressed and returned (either
        because this was less than *max_length* bytes, or because
        *max_length* was negative), *self.needs_input* will be set to True.

        Attempting to decompress data after the end of a frame is reached
        raises an EOFError.  Any data found after the end of the frame is
        ignored and saved in the self.unused_data attribute.
        """
        limit = _c_size(max_length)
        if self.eof:
            raise EOFError("Already at the end of a Zstandard frame.")
        given = self._snk_input + data if self._snk_input else data
        self._snk_input = b""
        self.needs_input = True
        reply = _decompress(self._snk_stream, given, limit)
        _raise(reply)
        out = _data(reply)
        left = _left(reply)
        rest = given[len(given) - left:] if left else b""
        if _ended(reply):
            self.eof = True
            self.needs_input = False
            self.unused_data = rest
        else:
            self._snk_input = rest
            # (with the output full, libzstd may hold more of it)
            self.needs_input = not rest and len(out) != max_length
        return out


def compress(data: bytes, level: int | None = None, options: dict[int, int] | None = None, zstd_dict: Any = None) -> bytes:
    """Return Zstandard compressed *data* as bytes.

    *level* is an int specifying the compression level to use, defaulting to
    COMPRESSION_LEVEL_DEFAULT ('3').
    *options* is a dict object that contains advanced compression
    parameters. See CompressionParameter for more on options.
    *zstd_dict* is a ZstdDict object, a pre-trained Zstandard dictionary.
    See the function train_dict for how to train a ZstdDict on sample data.

    For incremental compression, use a ZstdCompressor instead.
    """
    comp = ZstdCompressor(level=level, options=options, zstd_dict=zstd_dict)
    return comp.compress(data, mode=2)


def decompress(data: bytes, zstd_dict: Any = None, options: dict[int, int] | None = None) -> bytes:
    """Decompress one or more frames of Zstandard compressed *data*.

    *zstd_dict* is a ZstdDict object, a pre-trained Zstandard dictionary.
    See the function train_dict for how to train a ZstdDict on sample data.
    *options* is a dict object that contains advanced compression
    parameters. See DecompressionParameter for more on options.

    For incremental decompression, use a ZstdDecompressor instead.
    """
    results: list[bytes] = []
    while True:
        decomp = ZstdDecompressor(options=options, zstd_dict=zstd_dict)
        results.append(decomp.decompress(data))
        if not decomp.eof:
            raise ZstdError("Compressed data ended before the end-of-stream marker was reached")
        data = decomp.unused_data
        if not data:
            break
    return b"".join(results)

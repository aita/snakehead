# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Response classes used by urllib.

The base class, addbase, defines a minimal file-like interface,
including read() and readline().  The typical response object is an
addinfourl instance, which defines an info() method that returns
headers and a geturl() method that returns the url.

Snakehead: CPython 3.14's Lib/urllib/response.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; the
classes stand on io's BufferedIOBase, over any file of bytes.
"""

import io
from collections.abc import Iterator
from typing import Any, Self

__all__ = ["addbase", "addclosehook", "addinfo", "addinfourl"]


class addbase(io.BufferedIOBase):
    """Base class for addinfo and addclosehook. Is a good idea for garbage collection."""

    def __init__(self, fp: Any) -> None:
        super().__init__()
        # Keep reference around as this was part of the original API.
        self.fp: Any = fp

    def __repr__(self) -> str:
        return "<%s at %r whose fp = %r>" % (self.__class__.__name__, id(self), self.fp)

    def __enter__(self) -> Self:
        if self.fp.closed:
            raise ValueError("I/O operation on closed file")
        return self

    @property
    def closed(self) -> bool:
        return self.fp.closed

    def readable(self) -> bool:
        return True

    def fileno(self) -> int:
        return self.fp.fileno()

    def read(self, size: int | None = -1, /) -> bytes:
        return self.fp.read(size)

    def read1(self, size: int | None = -1, /) -> bytes:
        return self.fp.read1(size)

    def readline(self, size: int | None = -1, /) -> bytes:
        return self.fp.readline(size)

    def __iter__(self) -> Iterator[bytes]:
        while True:
            line = self.fp.readline()
            if not line:
                return
            yield line

    def close(self) -> None:
        self.fp.close()


class addclosehook(addbase):
    """Class to add a close hook to an open file."""

    def __init__(self, fp: Any, closehook: Any, *hookargs: Any) -> None:
        super().__init__(fp)
        self.closehook: Any = closehook
        self.hookargs: Any = hookargs

    def close(self) -> None:
        closehook = self.closehook
        self.closehook = None
        try:
            if closehook:
                closehook(*self.hookargs)
        finally:
            super().close()


class addinfo(addbase):
    """class to add an info() method to an open file."""

    def __init__(self, fp: Any, headers: Any) -> None:
        super().__init__(fp)
        self.headers: Any = headers

    def info(self) -> Any:
        return self.headers


class addinfourl(addinfo):
    """class to add info() and geturl() methods to an open file."""

    def __init__(self, fp: Any, headers: Any, url: str, code: Any = None) -> None:
        super().__init__(fp, headers)
        self.url: str = url
        self.code: Any = code

    @property
    def status(self) -> Any:
        return self.code

    def getcode(self) -> Any:
        return self.code

    def geturl(self) -> str:
        return self.url

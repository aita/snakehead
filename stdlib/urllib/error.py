# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Exception classes raised by urllib.

The base exception class is URLError, which inherits from OSError.  It
doesn't define any behavior of its own, but is the base class for all
exceptions defined in this package.

HTTPError is an exception class that is also a valid HTTP response
instance.  It behaves this way because HTTP protocol errors are valid
responses, with a status code, headers, and a body.  In some contexts,
an application may want to handle an exception like a regular
response.

Snakehead: CPython 3.14's Lib/urllib/error.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; HTTPError has the
methods of a response written into it, and is no addinfourl, as a class here has one built-in base.
"""

import io
from typing import Any, Self

__all__ = ["URLError", "HTTPError", "ContentTooShortError"]


class URLError(OSError):
    # URLError is a sub-type of OSError, but it doesn't share any of
    # the implementation.  need to override __init__ and __str__.
    def __init__(self, reason: Any, filename: Any = None) -> None:
        super().__init__(reason)
        self.reason: Any = reason

    def __str__(self) -> str:
        return "<urlopen error %s>" % self.reason


class HTTPError(URLError):
    """Raised when HTTP error occurs, but also acts like non-error return"""

    def __init__(self, url: str, code: int, msg: Any, hdrs: Any, fp: Any) -> None:
        super().__init__(msg)
        self.url: str = url
        self.code: int = code
        self.msg: Any = msg
        self.hdrs: Any = hdrs
        self.headers: Any = hdrs
        self.fp: Any = io.BytesIO() if fp is None else fp

    def __str__(self) -> str:
        return "HTTP Error %s: %s" % (self.code, self.msg)

    def __repr__(self) -> str:
        return "<HTTPError %s: %r>" % (self.code, self.msg)

    @property
    def status(self) -> int:
        return self.code

    @property
    def closed(self) -> bool:
        return self.fp.closed

    def getcode(self) -> int:
        return self.code

    def geturl(self) -> str:
        return self.url

    def info(self) -> Any:
        return self.headers

    def read(self, size: int | None = -1, /) -> bytes:
        return self.fp.read(size)

    def readline(self, size: int | None = -1, /) -> bytes:
        return self.fp.readline(size)

    def readlines(self) -> Any:
        out = []
        while True:
            line = self.fp.readline()
            if not line:
                return out
            out.append(line)

    def close(self) -> None:
        self.fp.close()

    def __enter__(self) -> Self:
        return self

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:
        self.close()


class ContentTooShortError(URLError):
    """Exception raised when downloaded size does not match content-length."""

    def __init__(self, message: str, content: Any) -> None:
        super().__init__(message)
        self.content: Any = content

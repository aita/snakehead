# SPDX-License-Identifier: MIT AND PSF-2.0
"""WSGI-related types for static type checking

Snakehead: names for the types of an application written with hints. StartResponse and FileWrapper are Callables, where CPython
has Protocols with a __call__, and an application gives a list of bytes or None of these names: a generator has a type of its own.

The names are those of CPython 3.14's Lib/wsgiref/types.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF
License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: as above.
"""

from collections.abc import Callable
from typing import Any, Protocol, TypeAlias

__all__ = ["StartResponse", "WSGIEnvironment", "WSGIApplication", "InputStream", "ErrorStream"]


StartResponse: TypeAlias = Callable[[str, list[tuple[str, str]]], Any]
WSGIEnvironment: TypeAlias = dict[str, Any]
WSGIApplication: TypeAlias = Callable[[WSGIEnvironment, StartResponse], list[bytes]]


class InputStream(Protocol):
    """WSGI input stream as defined in PEP 3333"""

    def read(self, size: int, /) -> bytes: ...
    def readline(self, size: int, /) -> bytes: ...


class ErrorStream(Protocol):
    """WSGI error stream as defined in PEP 3333"""

    def flush(self) -> None: ...
    def write(self, s: str, /) -> int: ...

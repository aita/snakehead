# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""The Protocols of files and what closes, as a program sees them: `from snakehead.types import Closable, Seekable`
(the compiler reads that import as one of this module; cpython-compat has the CPython side)."""
from typing import Protocol

__all__ = ["Closable", "Seekable"]


class Closable(Protocol):
    """What is closed when its use is over: a file, a program's own class."""

    def close(self) -> None: ...


class Seekable(Protocol):
    """A file, or what is read as one, with a position that can be set."""

    def seek(self, pos: int, whence: int = 0, /) -> int: ...
    def tell(self) -> int: ...

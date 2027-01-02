# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""A lock for a standard module's own state that does not bring threading: nothing in a program without threads, which stays one
(warnings; an import of threading makes every program that warns one with threads, which WebAssembly and the mini collector have not)."""

from types import TracebackType

from snakehead import cpp

__all__ = ["Turns"]


class Turns:
    """`with turns:`, by one thread at a time; the one that has it may enter again."""

    def __init__(self) -> None:
        self._held = 0
        self._holder = 0
        self._depth = 0

    def __enter__(self) -> None:
        _claim(self)
        self._depth += 1

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> None:
        self._depth -= 1
        if self._depth == 0:
            _leave(self)


@cpp("snakehead::threading::claim", raises=False, allocates=None, waits=True)
def _claim(turns: Turns) -> bool:
    """Once no other thread has it; False where this one has it already (stdlib/io.py has a file's so)."""
    ...


@cpp("snakehead::threading::unclaim", raises=False, allocates=None)
def _leave(turns: Turns) -> None: ...

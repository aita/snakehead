# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""importlib: import_module, for a module that the program names while it runs.

It is found among the modules imported already, then among the program's own, then on sys.path, which starts
empty: there it is NAME.shbc, which `snakehead vm --module NAME.py` makes (CPython finds NAME.py). The image is
verified before anything of it runs. The register VM runs it, which a program compiled to C++ holds for that
(docs/design/loading.md).
"""
from __future__ import annotations

from typing import Any

from snakehead.pragma import cpp

__all__ = ["import_module"]


@cpp("snakehead::loading::import_module", allocates="runs a module, which may do anything")
def _import_module(name: str, /) -> Any: ...


# A program compiled to C++ gives what the modules it loads may import of it: a module's name, its names and what they
# are, and a function that gives a name's value; None for a module that build(register=...) does not name. The
# compiler writes the calls (Driver.Exports).
@cpp("snakehead::loading::provide", raises=False, allocates="keeps the names")
def _provide(name: str, names: str, get: Any, /) -> None: ...


# The first thing since the last call that CPython does and Snakehead refused, by the message of the exception it raised
# then; "" where there was none. For the runner of `snakehead test` (Driver.Tests).
@cpp("snakehead::loading::refused", raises=False, allocates="a str")
def _refused() -> str: ...


# For its capsys: what is printed is kept, not written, while `on`; the bytes that were since the last call; and whether
# something was written that may not be as in CPython, a log's line or a report (`note`: that it is now).
@cpp("snakehead::loading::capture", raises=False, allocates="keeps what is printed")
def _capture(on: bool, /) -> None: ...


@cpp("snakehead::loading::captured", raises=False, allocates="a bytes")
def _captured(err: bool, /) -> bytes: ...


@cpp("snakehead::loading::wrote_aside", raises=False, allocates=None)
def _aside(note: bool, /) -> bool: ...


def import_module(name: str, package: str | None = None) -> Any:
    """Import a module.

    The 'package' argument is required when performing a relative import. It
    specifies the package to use as the anchor point from which to resolve the
    relative import to an absolute import.
    """
    if not name.startswith("."):
        if not name:
            raise ValueError("Empty module name")
        return _import_module(name)
    if not package:
        raise TypeError(f"the 'package' argument is required to perform a relative import for {name!r}")
    level = len(name) - len(name.lstrip("."))
    parts = package.rsplit(".", level - 1)
    if len(parts) < level:
        raise ImportError("attempted relative import beyond top-level package")
    rest = name[level:]
    return _import_module(f"{parts[0]}.{rest}" if rest else parts[0])

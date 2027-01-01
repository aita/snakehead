# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""importlib: import_module, for a module that the program names while it runs.

It is found among the modules imported already, then among the program's own, then on sys.path, which starts
empty: there it is NAME.shbc, which `snakehead build --lib --vm NAME.py` makes (CPython finds NAME.py). The image is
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
# are, a function that gives a name's value and one that sets it; None for a module that modules in [exports] does not name. The
# compiler writes the calls (Driver.Exports).
@cpp("snakehead::loading::provide", raises=False, allocates="keeps the names")
def _provide(name: str, names: str, get: Any, set: Any, /) -> None: ...


# ... and the names of the standard modules that such a program gives beside its own, from the image that it holds of them (Driver.Standard), and of
# those that it refuses, a space between them
@cpp("snakehead::loading::standard", raises=False, allocates="keeps the names")
def _standard(names: str, refused: str, /) -> None: ...


# The classes that a loaded module may derive from: a module's name, what each class has (Driver.Adapters), and a function that gives by its
# name the class below it that stands for those to come
@cpp("snakehead::loading::derivable", raises=False, allocates="keeps the names")
def _derivable(module: str, facts: str, get: Any, /) -> None: ...


# A function that the runtime finds by its name: what the compiler writes for it is there where something names it (Driver.Exports.steps)
@cpp("snakehead::loading::keep", raises=False, allocates="nothing")
def _keep(function: Any, /) -> None: ...


# The first thing since the last call that CPython does and Snakehead refused, by the message of the exception it raised
# then; "" where there was none. For the runner of `snakehead test` (Driver.Tests).
@cpp("snakehead::loading::refused", raises=False, allocates="a str")
def _refused() -> str: ...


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

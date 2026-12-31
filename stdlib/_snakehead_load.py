# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""The imports of a module that was compiled alone (`snakehead build --lib --vm`; compiler/ocaml/src/syntax/loaded.ml):
made when it runs, in CPython's order, by the register VM that loaded it (docs/design/loading.md, 3)."""
from __future__ import annotations

from typing import Any

from snakehead.pragma import cpp

__all__ = ["_snk_above", "_snk_above_call", "_snk_derive", "_snk_import", "_snk_import_as", "_snk_import_from", "_snk_same", "_snk_star", "_snk_star_has"]


@cpp("snakehead::loading::import_first", allocates="runs a module, which may do anything")
def _snk_import(name: str, /) -> Any: ...


@cpp("snakehead::loading::import_module", allocates="runs a module, which may do anything")
def _snk_import_as(name: str, /) -> Any: ...


@cpp("snakehead::loading::import_from", allocates="runs a module, which may do anything")
def _snk_import_from(module: str, name: str, /) -> Any: ...


# from module import *: the import, which must have none of the names `taken`, a space between; and whether it gives one
@cpp("snakehead::loading::star", allocates="runs a module, which may do anything")
def _snk_star(module: str, taken: str, /) -> None: ...


@cpp("snakehead::loading::star_has", allocates="a str")
def _snk_star_has(module: str, name: str, /) -> bool: ...


# A class that derives from one of such a module: `own` has what its body binds, `abstract` its methods without an
# implementation, a space between
@cpp("snakehead::loading::derive", allocates="a class")
def _snk_derive(own: Any, base: Any, name: str, abstract: str, /) -> Any: ...


# super().name in a method of the class
@cpp("snakehead::loading::above", allocates="a method")
def _snk_above(cls: Any, self: Any, name: str, /) -> Any: ...


# ... and super().name(*args, **kws)
@cpp("snakehead::loading::above_call", allocates="calls a method, which may do anything")
def _snk_above_call(cls: Any, self: Any, name: str, args: Any, kws: Any, /) -> Any: ...


# x, of which the compiler knows nothing
@cpp("snakehead::loading::same", raises=False, allocates="nothing")
def _snk_same(x: Any, /) -> Any: ...

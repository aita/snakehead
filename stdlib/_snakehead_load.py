# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""The imports of a module that was compiled alone (`snakehead vm --module`; compiler/ocaml/src/syntax/loaded.ml):
made when it runs, in CPython's order, by the register VM that loaded it (docs/design/loading.md, 3)."""
from __future__ import annotations

from typing import Any

from snakehead.pragma import cpp

__all__ = ["_snk_import", "_snk_import_as", "_snk_import_from"]


@cpp("snakehead::loading::import_first", allocates="runs a module, which may do anything")
def _snk_import(name: str, /) -> Any: ...


@cpp("snakehead::loading::import_module", allocates="runs a module, which may do anything")
def _snk_import_as(name: str, /) -> Any: ...


@cpp("snakehead::loading::import_from", allocates="runs a module, which may do anything")
def _snk_import_from(module: str, name: str, /) -> Any: ...

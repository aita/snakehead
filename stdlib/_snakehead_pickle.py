# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""What pickle asks of the program's classes: the runtime's functions (docs/design/pickle.md)."""
from __future__ import annotations

from typing import Any

from snakehead.pragma import cpp

__all__ = ["blank", "classes", "facts"]


@cpp("snakehead::pickle::classes", raises=False, allocates="a list")
def classes() -> Any:
    """The program's classes, and on the register VM those of its library too"""


@cpp("snakehead::pickle::blank", raises=False, allocates="an object")
def blank(cls: Any, /) -> Any:
    """An object of the class with no field set: it is to be reached by no code of the program before they are.
    None: none can be made"""


@cpp("snakehead::pickle::facts", raises=False, allocates="a list")
def facts(cls: Any, /) -> Any:
    """[what the class is, its special methods in a str, its and its bases' modules in another, in a third what of its fields typed
    code holds in a form of its own ("name:what;", snakehead::dyn::PickledClass::held), then a name and whether every object has it for each field]"""

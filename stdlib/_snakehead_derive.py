# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""What the class below each of the program's asks, which stands for those that the modules it loads derive from it
(compiler/ocaml/src/driver/adapters.ml, runtime/vm/derived.inc; docs/design/loading.md, 11)."""
from __future__ import annotations

from typing import Any

from snakehead.pragma import cpp

__all__ = ["over", "over_value", "plain_repr"]


# What the class of the object self has for a method, bound to it, or None where the program's own is meant
@cpp("snakehead::loading::over", allocates="a function's object")
def over(self: Any, name: str, /) -> Any: ...


# ... and the value of a property or a class attribute: `value` where it has none
@cpp("snakehead::loading::over_value", allocates="calls a property's function")
def over_value(self: Any, name: str, value: Any, /) -> Any: ...


# object's own text of self
@cpp("snakehead::loading::plain_repr", raises=False, allocates="a str")
def plain_repr(self: Any, /) -> str: ...

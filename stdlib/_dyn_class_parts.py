# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""What _dyn_classes.py, which is dynamic code, asks of the runtime."""

from __future__ import annotations

from typing import Any

from snakehead.pragma import cpp


@cpp("snakehead::dyn::about_type", raises=False, allocates="a list")
def about(cls: Any, /) -> Any:
    """[the base of the type cls or None, the names of its attributes in a str: None for a class that is no built-in type]"""


@cpp("snakehead::dyn::function_attributes", raises=False, allocates="a dict")
def attributes(f: Any, /) -> Any:
    """The dict of the attributes that the program gave the function f, f's own. None: f is no function of the program's"""

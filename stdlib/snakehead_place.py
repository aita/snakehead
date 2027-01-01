# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""__file__ in a program that is built to be moved (Syntax.Place): the compiler reads a module's __file__ as
_program_file("path/of/module.py"), the place beside or inside the program where data in [application] laid the files."""

from snakehead import cpp

__all__ = ["_program_file"]


@cpp("snakehead::program_file", raises=False, allocates="allocates a str")
def _program_file(name: str) -> str: ...

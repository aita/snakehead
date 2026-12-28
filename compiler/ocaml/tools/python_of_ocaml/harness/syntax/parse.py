# SPDX-License-Identifier: MIT
"""In place of parse.py: the parser is written by Menhir, and is not translated."""

from __future__ import annotations

from ocaml_rt import Unreachable
from syntax import ast


def expr_of_string(s: bytes) -> ast.Expr:
    raise Unreachable()

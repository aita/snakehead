# SPDX-License-Identifier: MIT
"""What the parts of the checker of bodies ask one another (Crossing in compiler/ocaml/src/semantic/crossing.ml): each part is
functions that take the knot as their first argument and ask it for what is another's. In the checker the knot is all the
parts together; in a part's test, the answers the compiler gave (check_replay.py)."""

from __future__ import annotations

from typing import Protocol

from hir import hir
from semantic.check_state import BodyState
from syntax.pyast import Expr, Keyword, Loc, Stmt


class Knot(Protocol):
    def expr(self, body: BodyState, x: Expr, expected: hir.Ty | None) -> hir.Expr:
        """An expression's HIR; `expected`: the type its place wants, which gives a display or a lambda its own."""
        ...

    def cond(self, body: BodyState, x: Expr) -> hir.Expr:
        """A condition: any value taken as true or false."""
        ...

    def call(
        self, body: BodyState, loc: Loc, f: Expr, args: list[Expr], keywords: list[Keyword], expected: hir.Ty | None
    ) -> hir.Expr: ...

    def block(self, body: BodyState, ss: list[Stmt]) -> list[hir.Stmt]: ...

    def stmt(self, body: BodyState, s: Stmt) -> list[hir.Stmt]: ...

    def fields(self, body: BodyState, c: hir.Cls) -> None:
        """Has a class's fields found, if its __init__ was not checked yet."""
        ...

    def new_stmt(self, s: hir.StmtDesc, loc: Loc) -> hir.Stmt:
        """A statement of the part's own, numbered."""
        ...

# SPDX-License-Identifier: MIT
"""In place of the compiler's Driver.Workers: the C++ of all modules is made here, with no process beside this one."""
from __future__ import annotations

from collections.abc import Callable

from ocaml_rt import Cons, list_init


class T:
    pass


def start(alone: bool, count: int, weights: list[int]) -> T:
    return T()


def exchange[B](t: T, n: int, x: Callable[[int], B]) -> Cons[B] | None:
    return list_init(n, x)


def results[B](t: T, n: int, x: Callable[[int], B]) -> Cons[B] | None:
    return list_init(n, x)


def or_alone[B](f: Callable[[bool], B]) -> B:
    return f(True)

# SPDX-License-Identifier: MIT AND BSD-3-Clause
"""binary-trees driven by a host, so that the collector runs: the driver (bintrees_run.cpp;
run.py under CPython) calls `one` once per tree and takes a collector step after each call,
at script depth 0, as an engine does between frames.

After the Computer Language Benchmarks Game's program, under its Revised BSD license: Copyright (c)
2004-2008 Brent Fulgham, 2005-2025 Isaac Gouy (snakehead/tools/bench_drafts/langs/LICENSE-BENCHMARKS-GAME).
"""
from __future__ import annotations


class Node:
    def __init__(self, left: Node | None, right: Node | None) -> None:
        self.left = left
        self.right = right


def make(d: int) -> Node:
    if d == 0:
        return Node(None, None)
    return Node(make(d - 1), make(d - 1))


def check(n: Node) -> int:
    left = n.left
    right = n.right
    if left is None or right is None:
        return 1
    return 1 + check(left) + check(right)


def one(d: int) -> int:
    """Make a tree of depth d, walk it, and drop it."""
    return check(make(d))

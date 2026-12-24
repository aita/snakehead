# SPDX-License-Identifier: MIT
"""A class some of whose fields may not be set (Node(1) returns before them)."""
from __future__ import annotations


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        if n == 1:
            return
        self.name = "f"
        self.kids: list[int] = [n]
        self.next: Node | None = None
        self.at = 1

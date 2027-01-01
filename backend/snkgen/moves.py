# SPDX-License-Identifier: MIT
"""Moves that are made at once, as on an edge or before a call: in which order, and what is kept aside."""

from __future__ import annotations

VALUE = 1 << 30  # a move's source: this and a constant's number


class Moves:
    """Moves that are made at once: none is written before it was read."""

    def __init__(self) -> None:
        self.to: list[int] = []
        self.source: list[int] = []  # a place, or VALUE and a constant
        self.floats: list[bool] = []

    def add(self, to: int, source: int, floats: bool) -> None:
        if to != source:
            self.to.append(to)
            self.source.append(source)
            self.floats.append(floats)

    def ready(self) -> int:
        """One whose place no other reads; -1: they go round."""
        to, source, floats = self.to, self.source, self.floats
        n = len(to)
        for i in range(n):
            free = True
            for j in range(n):
                if source[j] == to[i] and (to[i] < 0 or floats[i] == floats[j]) and i != j:
                    free = False
                    break
            if free:
                return i
        return -1

# SPDX-License-Identifier: MIT
"""A linear congruential generator, as game scripts write one: the loads of this directory draw
every decision from it."""
from __future__ import annotations


class Rng:
    def __init__(self, seed: int) -> None:
        self.state = seed & 0x7FFFFFFF

    def below(self, n: int) -> int:
        self.state = (self.state * 1103515245 + 12345) & 0x7FFFFFFF
        return self.state % n

    def unit(self) -> float:
        """A float from 0 to 1."""
        return self.below(1000000) / 1000000.0

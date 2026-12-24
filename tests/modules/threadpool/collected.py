# SPDX-License-Identifier: MIT
from __future__ import annotations

from concurrent.futures import Future


class Collected:
    def __init__(self) -> None:
        self.futures: list[Future[int]] = []

    def add(self, f: Future[int]) -> None:
        self.futures.append(f)

    def total(self) -> int:
        return sum(f.result() for f in self.futures)

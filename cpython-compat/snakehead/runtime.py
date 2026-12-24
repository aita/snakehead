# SPDX-License-Identifier: MIT
"""snakehead.runtime: what a running program asks of Snakehead's runtime.

- `third_party_notices()`: the third-party notices a program carries, for a credits screen.
  Compiled, the text of the THIRD-PARTY-NOTICES.txt that snakehead build writes beside the
  program (the runtime's and the standard modules' notices, then what the program's hosts
  added); here, under CPython, the Snakehead part alone (the copy
  beside this file).
- `heap_info()` and `collect_for(us)`: the heap's figures and its collector's pauses, and the collector's work
  for what is left of a frame. Under a host that drives the program, `collect_for` does nothing and returns
  False (the host calls `snakehead_collect_within`).
"""
from __future__ import annotations

import gc
import os
import time
from dataclasses import dataclass

__all__ = ["HeapInfo", "collect_for", "heap_info", "third_party_notices"]


def third_party_notices() -> str:
    """The third-party notices of Snakehead's runtime and standard modules.

    A compiled program returns its whole THIRD-PARTY-NOTICES.txt, with what its hosts added."""
    with open(os.path.join(os.path.dirname(__file__), "THIRD-PARTY-NOTICES.txt"), encoding="utf-8") as f:
        return f.read()


@dataclass(frozen=True)
class HeapInfo:
    """What `heap_info()` gives. A pause is one uninterrupted piece of the collector's work.

    Under CPython, which does not say how many bytes its objects take, the byte figures are 0, and so is what threads share."""

    live_bytes: int
    used_bytes: int
    collections: int
    shared_bytes: int
    shared_collections: int
    last_pause_us: float
    longest_pause_us: float


class _Pauses:
    """The length of CPython's collections, from the first import of this module on."""

    def __init__(self) -> None:
        self.began = 0
        self.last = 0.0
        self.longest = 0.0

    def __call__(self, phase: str, info: dict[str, int]) -> None:
        if phase == "start":
            self.began = time.perf_counter_ns()
        else:
            self.last = (time.perf_counter_ns() - self.began) / 1000
            self.longest = max(self.longest, self.last)


_pauses = _Pauses()
gc.callbacks.append(_pauses)


def heap_info() -> HeapInfo:
    """The figures of the calling thread's heap and its collector now."""
    return HeapInfo(0, 0, sum(g["collections"] for g in gc.get_stats()), 0, 0, _pauses.last, _pauses.longest)


def collect_for(us: int) -> bool:
    """Under a host that drives the program this does nothing and returns False: the host calls
    snakehead_collect_within() between frames. In a stand-alone program: the collector's work for about
    `us` microseconds at most; True when nothing was left to do as it ended. With several
    threads it may take longer: a stop of them all waits until each comes to a safe point. Under CPython: nothing,
    True."""
    return True

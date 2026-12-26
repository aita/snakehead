# SPDX-License-Identifier: MIT
"""One part of a test's list: `--shard K/N` (K from 1 to N), for the slow tests.

A test that takes the option runs every N-th item of its list, from the K-th, or, where it says how long the
items take, those dealt to the K-th part (the longest first, each to the part with the least so far): the N parts are
disjoint and together are the whole list, and each takes about as long as the others. The parts run
on different machines (the CI), or at once on one: a test's build directories are named after its
part, as two builds into one directory wait for each other.
"""
from __future__ import annotations

import argparse
from collections.abc import Callable, Sequence
from pathlib import Path
from typing import NamedTuple, TypeVar

T = TypeVar("T")


class Shard(NamedTuple):
    k: int = 1
    n: int = 1

    def of(self, items: Sequence[T], seconds: Callable[[T], float] | None = None) -> list[T]:
        """This part of [items], in their order; an empty part is an error, not a test that passes.
        [seconds]: about how long an item takes, the same answer on every machine."""
        if seconds is None:
            part = list(items[self.k - 1::self.n])
        else:
            load = [0.0] * self.n
            mine = []
            for i in sorted(range(len(items)), key=lambda i: (-seconds(items[i]), i)):
                least = load.index(min(load))
                load[least] += seconds(items[i])
                if least == self.k - 1:
                    mine.append(i)
            part = [items[i] for i in sorted(mine)]
        if not part:
            raise SystemExit(f"--shard {self.k}/{self.n}: nothing to run (the list has {len(items)} items)")
        return part

    @property
    def suffix(self) -> str:
        """What a build directory's name ends with: nothing for the whole list."""
        return f"-{self.k}of{self.n}" if self.n > 1 else ""


def parse(text: str) -> Shard:
    k, slash, n = text.partition("/")
    if not (slash and k.isdecimal() and n.isdecimal() and 1 <= int(k) <= int(n)):
        raise argparse.ArgumentTypeError(f"{text!r} is not K/N with K from 1 to N")
    return Shard(int(k), int(n))


def named(file: Path) -> list[str]:
    """The names a --programs FILE lists, one a line."""
    return [line for line in file.read_text(encoding="utf-8").splitlines() if line]


def add_option(ap: argparse.ArgumentParser) -> None:
    ap.add_argument("--shard", type=parse, default=Shard(), metavar="K/N",
                    help="run only the K-th of N parts of the list (K from 1; tests/shard.py)")

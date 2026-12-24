# SPDX-License-Identifier: MIT
"""How long each part of a frame's Python takes."""

import time

PARTS = ["animate", "write", "cull", "record"]


class Times:
    def __init__(self) -> None:
        self.now: dict[str, float] = {
            part: 0.0 for part in PARTS
        }  # this frame's parts, in milliseconds
        self.last = time.perf_counter()
        self.history: list[dict[str, float]] = []
        self.keep = False  # every frame, for report()

    def start(self) -> None:
        self.now = {part: 0.0 for part in PARTS}
        self.last = time.perf_counter()

    def lap(self, part: str) -> None:
        """Gives the time since the last lap to this part."""
        t = time.perf_counter()
        self.now[part] += (t - self.last) * 1000.0
        self.last = t

    def total(self) -> float:
        return sum([self.now[part] for part in PARTS], 0.0)

    def done(self) -> None:
        if self.keep:
            self.history.append(self.now)

    def report(self, skip: int) -> None:
        """Prints each part's median, and what the slowest frames took."""
        frames = self.history[skip:]
        rows = [(part, [f[part] for f in frames]) for part in PARTS]
        rows.append(("frame", [sum([f[part] for part in PARTS], 0.0) for f in frames]))
        print(f"{'ms':>8} {'median':>8} {'mean':>8} {'99 %':>8} {'most':>8}   {len(frames)} frames")
        for name, values in rows:
            values.sort()
            n = len(values)
            mean = sum(values, 0.0) / n
            print(
                f"{name:>8} {values[n // 2]:8.3f} {mean:8.3f} "
                f"{values[n * 99 // 100]:8.3f} {values[-1]:8.3f}"
            )

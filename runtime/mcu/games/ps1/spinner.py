# SPDX-License-Identifier: MIT
"""Triangles and a pad on the PlayStation in typed Python: solids turn in integer arithmetic, the
pad moves the nearest one, cross adds a solid and circle takes one away. At its end it prints
what a frame cost (docs/design/consoles.md).

Every frame makes new point objects for the corners it turns, so the collector has work. It ends
after FRAMES frames, or never when that is 0.
"""
from typing import Final

from console import buttons, collect, collections, cycles, frame, free_bytes, live_bytes, longest_pause, wait_frame
from psx import begin, flip, rect, shaded, start, triangle

FRAMES: Final = 900
FRAME_CYCLES: Final = 564480   # the CPU's, at 60 frames a second

UP: Final = 16
RIGHT: Final = 32
DOWN: Final = 64
LEFT: Final = 128
CIRCLE: Final = 8192
CROSS: Final = 16384


class Point:
    def __init__(self, x: int, y: int, z: int) -> None:
        self.x = x
        self.y = y
        self.z = z


class Sines:
    """sin in units of 1/4096 for 256 steps of a turn, by a rotation repeated in integers."""

    def __init__(self) -> None:
        self.table: list[int] = []
        s = 0
        c = 1 << 28
        for _ in range(256):
            self.table.append(s >> 16)
            # one step: sin and cos of 2*pi/256 in units of 1/2**28
            s, c = (s * 268354610 + c * 6587527) >> 28, (c * 268354610 - s * 6587527) >> 28

    def sin(self, turn: int) -> int:
        return self.table[turn & 255]

    def cos(self, turn: int) -> int:
        return self.table[(turn + 64) & 255]


class Solid:
    """An octahedron: six corners, eight faces."""

    def __init__(self, x: int, y: int, size: int, speed: int) -> None:
        self.x = x
        self.y = y
        self.speed = speed
        self.turn = 0
        self.corners = [
            Point(size, 0, 0),
            Point(-size, 0, 0),
            Point(0, size, 0),
            Point(0, -size, 0),
            Point(0, 0, size),
            Point(0, 0, -size),
        ]

    def turned(self, sines: Sines) -> list[Point]:
        s = sines.sin(self.turn)
        c = sines.cos(self.turn)
        s2 = sines.sin(self.turn // 2)
        c2 = sines.cos(self.turn // 2)
        out: list[Point] = []
        for p in self.corners:
            x = (p.x * c - p.z * s) >> 12
            z = (p.x * s + p.z * c) >> 12
            y = (p.y * c2 - z * s2) >> 12
            z = (p.y * s2 + z * c2) >> 12
            out.append(Point(self.x + x * 256 // (256 + z), self.y + y * 256 // (256 + z), z))
        self.turn += self.speed
        return out

    def draw(self, sines: Sines) -> int:
        points = self.turned(sines)
        shown = 0
        for face in range(8):
            a = points[face & 1]
            b = points[2 + (face >> 1 & 1)]
            c = points[4 + (face >> 2 & 1)]
            side = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            odd = (face ^ face >> 1 ^ face >> 2) & 1
            if (side < 0) == (odd == 1):
                continue
            shaded(a.x, a.y, 0x2040FF, b.x, b.y, 0x20FF40, c.x, c.y, 0xFF6020)
            shown += 1
        return shown


def main() -> None:
    sines = Sines()
    solids = [Solid(160, 120, 60, 2)]
    for i in range(5):
        solids.append(Solid(40 + 60 * i, 40 + 160 * (i & 1), 24, 1 + i))
    start()
    collect()
    before = collections()
    work = 0
    worst = 0
    late = 0
    drawn = 0
    held = 0
    first = frame()
    done = 0
    while FRAMES == 0 or done < FRAMES:
        wait_frame()
        flip()
        shown = frame()
        began = cycles()
        last = held
        held = buttons()
        pressed = held & ~last
        hero = solids[0]
        if held & LEFT:
            hero.x -= 2
        if held & RIGHT:
            hero.x += 2
        if held & UP:
            hero.y -= 2
        if held & DOWN:
            hero.y += 2
        if pressed & CROSS and len(solids) < 24:
            n = len(solids)
            solids.append(Solid(20 + n * 53 % 280, 20 + n * 31 % 200, 16, 1 + n % 7))
        if pressed & CIRCLE and len(solids) > 1:
            solids.pop()
        begin(0x301008)
        rect(0, 220, 320, 20, 0x502818)
        triangle(8, 236, 16, 224, 24, 236, 0x00C0C0)
        for solid in solids:
            drawn += solid.draw(sines)
        used = cycles() - began
        work += used
        worst = max(worst, used)
        if frame() != shown:
            late += 1
        done += 1
    print(f"{len(solids)} solids, first at {solids[0].x}, {solids[0].y}")
    print(f"{done} frames in {frame() - first} of the display's, {late} late, {drawn // done} triangles a frame")
    print(f"work: {100 * (work // done) // FRAME_CYCLES}% of a frame, at worst {100 * worst // FRAME_CYCLES}%")
    print(f"collections: {collections() - before}, longest pause {longest_pause()} us")
    print(f"live {live_bytes()} bytes, free {free_bytes()}")


if __name__ == "__main__":
    main()

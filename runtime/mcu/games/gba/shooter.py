# SPDX-License-Identifier: MIT
"""A small game for the Game Boy Advance in typed Python: left and right move, A shoots, the
invaders come down. At its end it prints what a frame cost (docs/design/consoles.md).

Sprites over a mode 3 background; each shot and each spark is an object made when it is needed,
so the collector has work. The score counts and the game goes on when a wave is over; it ends
after FRAMES frames, or never when that is 0.
"""
from typing import Final

from console import buttons, collect, collections, cycles, frame, free_bytes, live_bytes, longest_pause, wait_frame
from gba import hide, pixel, rect, sprite, sprite_color, start, tile

FRAMES: Final = 1800
FRAME_CYCLES: Final = 280896   # the console's, 59.73 frames a second

A: Final = 1
RIGHT: Final = 16
LEFT: Final = 32

SHIP: Final = 512
INVADER: Final = 513
SHOT: Final = 514
SPARK: Final = 515



class Actor:
    def __init__(self, x: int, y: int, shape: int) -> None:
        self.x = x
        self.y = y
        self.tile = shape
        self.alive = True

    def step(self) -> None:
        pass


class Shot(Actor):
    def __init__(self, x: int, y: int) -> None:
        super().__init__(x, y, SHOT)

    def step(self) -> None:
        self.y -= 4
        if self.y < -8:
            self.alive = False


class Spark(Actor):
    def __init__(self, x: int, y: int) -> None:
        super().__init__(x, y, SPARK)
        self.left = 12

    def step(self) -> None:
        self.left -= 1
        if self.left == 0:
            self.alive = False


class Invader(Actor):
    def __init__(self, x: int, y: int) -> None:
        super().__init__(x, y, INVADER)


class Game:
    def __init__(self) -> None:
        self.ship = Actor(116, 148, SHIP)
        self.invaders: list[Invader] = []
        self.others: list[Actor] = []
        self.dx = 1
        self.wait = 0
        self.score = 0
        self.waves = 0
        self.drawn = 0
        self.new_wave()

    def new_wave(self) -> None:
        self.waves += 1
        self.invaders = [Invader(20 + 20 * c, 12 + 14 * r) for r in range(3) for c in range(8)]

    def control(self, held: int) -> None:
        if held & LEFT and self.ship.x > 0:
            self.ship.x -= 2
        if held & RIGHT and self.ship.x < gba_width() - 8:
            self.ship.x += 2
        if self.wait > 0:
            self.wait -= 1
        elif held & A:
            self.others.append(Shot(self.ship.x, self.ship.y - 6))
            self.wait = 8

    def move(self, turn_of: int) -> None:
        if turn_of % 2 == 0:
            turn = False
            for v in self.invaders:
                v.x += self.dx
                if v.x <= 0 or v.x >= gba_width() - 8:
                    turn = True
            if turn:
                self.dx = -self.dx
                for v in self.invaders:
                    v.y += 2
        for a in self.others:
            a.step()

    def hits(self) -> None:
        sparks: list[Actor] = []
        for a in self.others:
            if a.tile != SHOT:
                continue
            for v in self.invaders:
                if v.alive and abs(v.x - a.x) < 7 and abs(v.y - a.y) < 7:
                    v.alive = False
                    a.alive = False
                    self.score += 10
                    sparks.append(Spark(v.x, v.y))
                    break
        if sparks:
            self.invaders = [v for v in self.invaders if v.alive]
            self.others.extend(sparks)
        if not all_alive(self.others):
            self.others = [a for a in self.others if a.alive]
        if not self.invaders:
            self.new_wave()

    def draw(self) -> None:
        n = 0
        sprite(n, self.ship.x, self.ship.y, self.ship.tile)
        for v in self.invaders:
            n += 1
            sprite(n, v.x, v.y, v.tile)
        for a in self.others:
            n += 1
            sprite(n, a.x, a.y, a.tile)
        for i in range(n + 1, self.drawn + 1):
            hide(i)
        self.drawn = n


def gba_width() -> int:
    return 240


def all_alive(actors: list[Actor]) -> bool:
    for a in actors:
        if not a.alive:
            return False
    return True


def background() -> None:
    rect(0, 0, 240, 160, 2 << 10)
    seed = 7
    for _ in range(60):
        seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
        pixel(seed % 240, (seed >> 8) % 160, 0x5294)
    rect(0, 157, 240, 3, 12 << 5)


def shapes() -> list[str]:
    return [
        "...11......11......22.....1221...122221.112222111122221111....11",
        "3......3.3....3..333333.33.33.333333333333.33.333......3.3....3.",
        "...4.......4.......4.......4.......4.......4....................",
        "5..5..5..5.5.5....555...55555555..555....5.5.5..5..5..5.........",
    ]


def main() -> None:
    start(3, True)
    background()
    for i, color in enumerate([0x03FF, 0x7FFF, 0x03E0, 0x7FE0, 0x001F]):
        sprite_color(i + 1, color)
    for i, shape in enumerate(shapes()):
        tile(SHIP + i, shape)
    game = Game()
    collect()
    work = 0
    worst = 0
    late = 0
    pauses = collections()
    first = frame()
    done = 0
    while FRAMES == 0 or done < FRAMES:
        wait_frame()
        began = cycles()
        shown = frame()
        game.draw()
        game.control(buttons())
        game.move(done)
        game.hits()
        used = cycles() - began
        work += used
        worst = max(worst, used)
        if frame() != shown:
            late += 1
        done += 1
    print(f"score {game.score}, wave {game.waves}")
    print(f"{done} frames in {frame() - first} of the display's, {late} late")
    print(f"work: {100 * (work // done) // FRAME_CYCLES}% of a frame, at worst {100 * worst // FRAME_CYCLES}%")
    print(f"collections: {collections() - pauses}, longest pause {longest_pause()} us")
    print(f"live {live_bytes()} bytes, free {free_bytes()}")


if __name__ == "__main__":
    main()

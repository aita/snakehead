# SPDX-License-Identifier: MIT
# snakehead: mode=python
sounds: list[tuple[int, int, int]] = []


class App:
    def build(self, size):
        pass


def views(n: int) -> list[tuple[int, tuple[int, int, int]]]:
    return [(i, (i, i + 1, i + 2)) for i in range(n)]


def play(slot, volume, separation):
    sounds.append((slot, volume, separation))


def open_app(app):
    app.build(3)


def ticks():
    return 0

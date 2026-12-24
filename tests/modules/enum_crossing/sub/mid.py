# SPDX-License-Identifier: MIT
from sub.base import Mode, Size


class Item:
    def __init__(self, mode: Mode, size: Size) -> None:
        self.mode = mode
        self.size = size

    def flipped(self) -> Mode:
        return self.mode.flip()


def make() -> Item:
    return Item(Mode.ON, Size.M)


def modes() -> list[Mode]:
    return [Mode.ON, Mode.OFF]

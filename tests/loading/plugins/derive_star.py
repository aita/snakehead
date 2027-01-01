# SPDX-License-Identifier: MIT
from html import *
from derive_api import *
from derive_shapes import *


class Moon(Star):
    def area(self):
        return super().area() + 1


def main():
    print(escape("<a>"), Shape("s", 2).area(), show(Moon("m", 1)))
    print(make().name if False else made(lambda n: Moon(n, 2)), sorted([3, 1]))
    try:
        fail(AppError(7))
        raise PlainError("x")
    except PlainError as e:
        print(type(e).__name__, e)
    try:
        nothing
    except NameError as e:
        print(e)

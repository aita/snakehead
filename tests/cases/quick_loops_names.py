# SPDX-License-Identifier: MIT
# The names that a loop's quick copy makes are none of the program's (docs/design/quick-loops.md).
from array import array


def scaled(xs: array[float], items_1_len: float, xs_len_1: float, n: int) -> None:
    for i in range(n):
        xs[i] = xs[i] * items_1_len + xs_len_1


def moved(xs: array[float], items_1_len: int, items_len_1: int, n: int) -> None:
    for i in range(n):
        xs[items_1_len - items_len_1] = xs[i] + 1.0


def summed(xs: array[float], last_1_at: float, last_at_1: float, last_1: float, n: int) -> None:
    for i in range(1, n):
        xs[i] = xs[i - 1] + last_1_at + last_at_1 + last_1


class Held:
    def __init__(self) -> None:
        self.data = array("d", [1.0, 2.0, 3.0, 4.0])

    def add(self, data_1_len: float, data_len_1: float) -> None:
        for i in range(4):
            self.data[i] = self.data[i] * data_1_len + data_len_1


xs = array("d", [1.0, 2.0, 3.0, 4.0, 5.0, 6.0])
scaled(xs, 0.5, 0.25, 6)
print(list(xs))
moved(xs, 4, 3, 6)
print(list(xs))
summed(xs, 0.5, 0.25, 0.125, 6)
print(list(xs))
h = Held()
h.add(0.5, 3.0)
print(list(h.data))

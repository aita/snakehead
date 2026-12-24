# SPDX-License-Identifier: MIT
# Functions and methods with parameters of Iterable, Sequence and Mapping, of another module
import stats
from stats import Tally, spread, total


class Twice(Tally):
    def add_twice(self, xs: list[int]) -> None:
        self.add(xs)
        self.add(tuple(xs))


t = Twice()
t.add(range(3))
t.add_twice([1, 2])
print(
    total([1, 2]),
    total((3, 4)),
    total(range(4)),
    spread([1.0, 4.5]),
    spread((2.0, 2.5)),
    stats.total((5,)),
    t.n,
)
print(stats.keys_of({"a": 1, "b": 2}), stats.keys_of({1: "x"}))

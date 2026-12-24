# SPDX-License-Identifier: MIT
"""Ints given to float parameters of the standard modules' methods, converted without a word as their functions' are."""

import random
from collections import Counter
from datetime import timedelta


class R(random.Random):
    def twice(self) -> float:
        return super().uniform(1, 1) + self.uniform(2, 2)


r = random.Random(1)
print(
    r.uniform(1, 10),
    r.gauss(0, 1),
    r.triangular(0, 10, 5),
    r.choices([1, 2], [1, 3], k=2),
)
print(timedelta(hours=2, seconds=1.5), timedelta(1) * 2, sorted(Counter("aab")))
print(R(3).twice())

# SPDX-License-Identifier: MIT
# A big int that an operation gave back as it took it, and a collection while the frame's slot still names it
import gc


class Calls:
    def __init__(self) -> None:
        self.n = 0

    def same(self, v: int) -> int:
        self.n += 1
        gc.collect()
        return v


def product(a: int, k: Calls) -> int:
    total = 0
    for _ in range(3):
        q = a * a * k.same(a) * k.same(a)
        total += k.same(q)
    return total


def mixed(a: int, k: Calls) -> int:
    kept = [a + i for i in range(40)]
    x = a * a + k.same(a) * a - k.same(kept[3]) * (a + 1) * k.same(a)
    return x + sum(kept)


k = Calls()
print(product(2**80, k) == 3 * 2**320, mixed(2**90 + 7, k) % 1000003, k.n)

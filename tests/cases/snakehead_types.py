# SPDX-License-Identifier: MIT
# snakehead.types: the fixed-width types and Ordered, beside the standard module types; the names that
# `from snakehead import` gives are the same.
import heapq
from types import TracebackType

from snakehead import u8, wrap_i32
from snakehead.types import Ordered, f32, i32


class Quiet:
    def __enter__(self) -> i32:
        return i32(7)

    def __exit__(self, kind: type[BaseException] | None, value: BaseException | None, tb: TracebackType | None) -> bool:
        return value is not None and tb is not None


def largest[T: Ordered](xs: list[T]) -> T:
    best = xs[0]
    for x in xs:
        if best < x:
            best = x
    return best


def same(x: i32) -> i32:
    return x


def main() -> None:
    print(largest([3, 9, 4]), largest(["b", "a"]), f32(0.1) + 1)
    print(same(wrap_i32(2**31)), i32(5) + 1, u8(255) + 1)
    with Quiet() as n:
        print(n)
        raise ValueError("kept")
    heap = [i32(3), i32(1)]
    heapq.heapify(heap)
    print(heapq.heappop(heap))


main()

import json as j
import math
import time

from shop import Cart, total as t


async def nap(c: Cart) -> None:
    c.wait()
    time.sleep(0.0)  # snakehead: ignore[game.blocking]


def half(n):
    return n / 2


def first[T](xs: list[T]) -> T:
    return xs[0]


def show(c: Cart | None) -> None:
    if c is not None:
        print(f"{t(c):.2f}", c.add(2.0, n=3) is c)
    if math.sqrt(2.0) == 1.5 or half(3) == 1.0:
        print(j.loads("1") is None)


def shadowed(time: Cart) -> None:
    time.wait()


show(Cart())
shadowed(Cart())
print(first([1]), first(["a"]), 1 < 2 < 3, [x * x for x in [1, 2]], time.time() > 0)
foo = {"a": 1.5}
if foo["a"] == 1.5:  # snakehead: ignore[game.float-equal]
    print(sorted(foo, key=lambda k: k), not foo, b"\xff" == b"")

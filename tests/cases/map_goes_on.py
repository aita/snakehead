# SPDX-License-Identifier: MIT
# A function that raises does not end the map() or the filter() that called it.
from collections.abc import Iterator


def f(x: int) -> int:
    if x == 2:
        raise StopIteration
    if x == 4:
        raise ValueError("four")
    return x


def big(x: int) -> bool:
    if x == 3:
        raise ValueError("three")
    return x > 1


def drain(it: Iterator[int]) -> list[int]:
    out: list[int] = []
    while len(out) < 9:
        try:
            out.append(next(it))
        except ValueError:
            out.append(-1)
        except StopIteration:
            out.append(-2)
    return out


print(drain(map(f, [1, 2, 3, 4, 5])))
print(drain(filter(big, [1, 2, 3, 4, 5])))
for x in map(f, [1, 2, 3]):
    print(x)
it = map(f, [1, 2, 3])
for x in it:
    print(x)
print(next(it))
print(list(map(f, [1, 2, 3])))


def g() -> Iterator[int]:
    try:
        yield 1
        yield 4
    finally:
        print("closed")


m = map(f, g())
print(next(m))
try:
    next(m)
except ValueError:
    print("v")
print(next(m, 77))


def held() -> Iterator[int]:
    try:
        yield 1
        yield 0
        yield 2
    finally:
        print("closed")


def inv(x: int) -> float:
    return 1 / x


try:
    for y in map(inv, held()):
        print(y)
except ZeroDivisionError:
    print("caught")
try:
    print(list(map(inv, held())))
except ZeroDivisionError:
    print("caught")
try:
    print(sum(map(inv, map(int, held())), 0.0))
except ZeroDivisionError:
    print("caught")
try:
    for i, y in enumerate(map(inv, held())):
        print(y)
except ZeroDivisionError:
    print("caught")
n = map(inv, held())
try:
    for y in n:
        print(y)
except ZeroDivisionError:
    print("caught")
print(next(n))


def run() -> None:
    m = map(inv, held())
    for y in m:
        print(y)
        break
    print("left")


run()

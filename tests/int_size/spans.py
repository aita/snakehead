# SPDX-License-Identifier: MIT
# int-size: 64 32
"""With an int of a fixed size: ranges, random draws and hashes whose spans pass it, though no value does."""
import random
import json
from fractions import Fraction
from collections.abc import Iterator
from snakehead.types import i64, u32


def turns(a: int, b: int, k: int) -> list[int]:
    out: list[int] = []
    for i in range(a, b, k):
        if i == 7:
            continue
        out.append(i)
        if len(out) == 6:
            break
    return out


def back(a: int, b: int, k: int) -> list[int]:
    return [i for i in reversed(range(a, b, k))][:5]


def gen(a: int, b: int, k: int) -> Iterator[int]:
    for i in range(a, b, k):
        yield i


def held(xs: list[int], d: dict[int, str], s: set[int], x: i64, y: u32) -> None:
    print(x in xs, y in xs, x in d, y in s, x in (1, 2), y not in (1, 2), xs.count(x), d.get(x, "none"), d.pop(y, "gone"))
    s.discard(x)
    for k in (0, 1):
        try:
            print(d[x] if k == 0 else d[y])
        except KeyError as e:
            print("KeyError", e)
    try:
        xs.remove(x)
    except ValueError as e:
        print(e)


def main() -> None:
    print(turns(0, 2147483647, 1000000000), turns(-2147483647, 2147483647, 1500000000), turns(5, 10, 1), turns(5, 5, 1), turns(5, 9, -1))
    print(turns(2147483647, -2147483647, -2147483647), back(0, 2147483647, 1000000000), back(-2000000000, 2000000000, 999999999), back(10, 0, -3), back(3, 3, 1))
    print(list(gen(2147483000, 2147483647, 300)))
    try:
        turns(1, 2, 0)
    except ValueError as e:
        print(e)
    random.seed(5)
    print([random.randint(-1000000000, 1500000000) for _ in range(4)], random.randint(0, 2147483647), random.randint(-2147483647 - 1, 2147483647))
    print([random.randrange(-2000000000, 2000000000, 3) for _ in range(3)], random.randrange(2000000000, -2000000000, -7), random.randrange(-2147483647, 2147483647), random.randrange(0, 2147483647, 2147483647))
    print(random.randbytes(8), random.randbytes(4), random.randbytes(7), random.randbytes(1), random.randbytes(0), random.getrandbits(31))
    print(random.Random(3).randbytes(9), random.Random(4).randint(-2000000000, 2000000000))
    print(json.dumps(json.loads("[500000000, -99999999, 999999999, 2147483647, -2147483648]")))
    f = Fraction(1, 2)
    print(hash(f) == hash(0.5), hash(Fraction(-7, 3)) == hash(Fraction(-14, 6)), hash(Fraction(6, 2)) == hash(3), {0.75: 1}.get(0.75), len({Fraction(3, 4), Fraction(6, 8), Fraction(5, 7)}))
    print(hash(Fraction(-5, 4)) == hash(-1.25))
    held([1, 2], {1: "a"}, {3}, i64(5000000000), u32(4000000000))
    held([1, 2], {1: "a", 3: "c"}, {3}, i64(1), u32(3))
    print(-2147483648, [-2147483648, 5][0] + 1)
    match -2147483648 + len([]):
        case -2147483648:
            print("least")
        case _:
            print("no")


main()

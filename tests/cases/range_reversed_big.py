# SPDX-License-Identifier: MIT
# reversed(range(...)) whose bounds pass 64 bits, or do not, known only when the loop starts.
from collections.abc import Iterator


def back(a: int, z: int) -> list[int]:
    out: list[int] = []
    for i in reversed(range(a, z)):
        out.append(i)
        if len(out) == 4:
            break
    return out


def by(a: int, z: int) -> list[int]:
    return [i for i in reversed(range(a, z, 3))] + [i for i in reversed(range(z, a, -3))]


def total(n: int) -> int:
    t = 0
    for i in reversed(range(n)):
        if i % 2 == 0:
            continue
        t += i * (n - i)
        if n - i > 9:
            return t
    return t


def reassigned(a: int, z: int) -> list[int]:
    out: list[int] = []
    i = 5
    for i in reversed(range(a, z)):
        i *= 2
        out.append(i)
    out.append(i)
    return out


def gen(a: int, z: int) -> Iterator[int]:
    for i in reversed(range(a, z)):
        yield i


def main() -> None:
    for base in (0, -3, 2**31, 2**62 - 2, 2**62, 2**63 - 2, 2**63, 2**64, -(2**62) - 1, -(2**63) - 2, 2**100):
        print(back(base, base + 5), by(base, base + 8), reassigned(base, base + 3), list(gen(base, base + 3)))
        print(back(base, base), by(base, base - 1), reassigned(base, base - 5), [i for i in gen(base, base)])
    print(total(6), total(2**62 + 1), total(2**70))
    print(back(-(2**70), 3), back(3, 2**70), back(-(2**63), 2**63), back(-(2**63) - 1, 2**63 - 1))
    for i in reversed(range(2**63 - 3, 2**63 + 2)):
        print(i, end=" ")
    print()
    xs = [1, 2, 3]
    print([xs[i] for i in reversed(range(len(xs)))])


main()

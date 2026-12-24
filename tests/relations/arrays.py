# SPDX-License-Identifier: MIT
"""An array.array beside a list: what is done with the one leaves what is known of the other."""
from array import array


def sums(xs: list[int], a: array[int]) -> int:
    n = len(xs)
    t = 0
    for i in range(n):
        a[i % 2] = t
        a[0] += 1
        t += xs[i] + a[1] + len(a)
        if i + 1 < n:
            t += xs[i + 1]
    return t


def grows(xs: list[int], a: array[int]) -> int:
    if len(xs) < 3:
        return 0
    a.append(xs[0])
    a.extend(xs)
    a += array("q", [1])
    return xs[2] + a.pop()


def filled(a: array[int], xs: list[int]) -> list[int]:
    out = a.tolist()
    out.append(1)
    return [out[0], out[len(out) - 1], len(xs)]


def main() -> None:
    a = array("q", [1, 2])
    print(sums([1, 2, 3], a), grows([1, 2, 3], a), filled(a, [1]), a)


main()

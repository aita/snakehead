# SPDX-License-Identifier: MIT
"""Functions for tests/py_test.py: ints that grow large, signs, the ends of lists. Each takes one int."""


def grows(n: int) -> int:
    x = 3
    for i in range(n):
        x = x * x - i
        if i % 4 == 3:
            x = x % 1000003
    return x


def edge(n: int) -> int:
    # sums around the largest int of one word
    x = 4611686018427387900
    y = -4611686018427387900
    i = 0
    while i < n:
        x += i
        y -= i
        i += 1
    return x + y * 3 + (x & 255) - (y & 1023)


def signs(n: int) -> int:
    s = 0
    for i in range(n):
        a = i - 7
        s = s * 3 + a % 5 + (a * -11) % 13 + a % -4
        if a == s or a != 3 and s <= a:
            s ^= 21
    return s | 1


def counted(n: int) -> int:
    # its bounds are numbers, so nothing in it needs a test for a large int
    s = 0
    for i in range(100):
        for j in range(50):
            s = (s + i * j) % 65536
    return s + n


def down(n: int) -> int:
    s = 0
    for i in range(n, -n, -3):
        s += i * i
    return s


def back(n: int) -> int:
    xs = [n, n + 1, n + 2]
    xs.append(n * n)
    xs[-2] = 5
    return xs[-1] * 100 + xs[-3] * 10 + xs[2]


def beyond(n: int) -> int:
    xs = [1, 2, 3]
    return xs[n]


def by_zero(n: int) -> int:
    return 7 % (n - 4)


def mean(n: int) -> float:
    xs = [float(i) * 0.25 for i in range(n)]
    t = 0.0
    for x in xs:
        if x != 1.0:
            t = t + x if x < 2.5 else t - x
    return t


def text(n: int) -> int:
    s = "abc"
    count = 0
    for i in range(n):
        s = s + "xyz"[i % 3]
        if "cx" in s and s[-1] == "y":
            count += len(s)
        elif s > "b" or s[1:3] != "bc":
            count -= 1
    return count * 2 + len(str(n).zfill(5)) + s.find("zx") + abs(-n)


def halves(n: int) -> float:
    x = abs(1.5 - n) / 2
    return x if int(x) % 2 == 0 else -x


def largest(n: int) -> int:
    xs = [i * 7 % 5 for i in range(n)]
    ys = sorted(xs)
    xs.reverse()
    return max(xs) * 100 + ys[0] + min(3, n) + (1 if 4 in xs else 0)


class Switch:
    def __init__(self, on: bool, name: str) -> None:
        self.on = on
        self.name = name


def refuses(n: int) -> int:
    s = Switch(n > 4, "many")
    if s.on and n % 2 == 0:
        raise ValueError(s.name)
    s.on = not s.on
    if n > 100:
        raise ZeroDivisionError
    return 10 if s.on else 20

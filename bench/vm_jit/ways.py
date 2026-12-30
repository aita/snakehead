# SPDX-License-Identifier: MIT
"""For units of recorded ways (docs/design/trace-jit.md): objects made and dropped in a loop, and loops whose
branches go either way, which they are the worst at."""
import sys
import time


class Vec:
    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y

    def add(self, o: "Vec") -> "Vec":
        return Vec(self.x + o.x, self.y + o.y)

    def scale(self, k: float) -> "Vec":
        return Vec(self.x * k, self.y * k)

    def dot(self, o: "Vec") -> float:
        return self.x * o.x + self.y * o.y


def dropped(n: int) -> float:
    a = Vec(0.5, 0.25)
    t = 0.0
    for i in range(n):
        t += a.scale(i * 0.001).add(a).dot(a)
    return t


def carried(n: int) -> float:
    p = Vec(0.0, 0.0)
    v = Vec(1.0, 0.5)
    for i in range(n):
        v = v.add(p.scale(-0.001))
        p = p.add(v.scale(0.01))
    return p.x + p.y


def stored(n: int) -> float:   # (each is kept: it has to be made)
    held = [Vec(0.0, 0.0) for _ in range(64)]
    for i in range(n):
        held[i % 64] = held[(i + 7) % 64].add(Vec(1.0, 0.5))
    return sum([v.x for v in held], 0.0)


class Shape:
    def area(self) -> int:
        return 0


class Square(Shape):
    def __init__(self, a: int) -> None:
        self.a = a

    def area(self) -> int:
        return self.a * self.a


class Box(Shape):
    def __init__(self, a: int, b: int) -> None:
        self.a = a
        self.b = b

    def area(self) -> int:
        return self.a * self.b


def one_class(n: int) -> int:
    shapes: list[Shape] = [Square(k) for k in range(100)]
    t = 0
    for i in range(n):
        t += shapes[i % 100].area()
    return t


def two_classes(n: int) -> int:
    shapes: list[Shape] = [Square(k) if k * k % 7 < 3 else Box(k, 3) for k in range(100)]
    t = 0
    for i in range(n):
        t += shapes[i % 100].area()
    return t


def split(x: int) -> tuple[int, int]:
    return x // 10, x % 10


def tuples(n: int) -> int:
    t = 0
    for i in range(n):
        q, r = split(i)
        t += q * 3 + r
    return t


def six_branches(n: int) -> int:   # 64 ways a round, each as often as the others
    a = 12345
    t = 0
    for i in range(n):
        a = (a * 1103515245 + 12345) % 2147483648
        if a & 65536:
            t += 1
        else:
            t -= 2
        if a & 131072:
            t ^= 3
        else:
            t += 5
        if a & 262144:
            t += i & 7
        else:
            t -= i & 3
        if a & 524288:
            t ^= 9
        else:
            t += 11
        if a & 1048576:
            t -= 4
        else:
            t += 6
        if a & 2097152:
            t ^= 1
        else:
            t += 2
    return t


def main() -> None:
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(dropped(200000 * k))
    print(f"part dropped: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(carried(200000 * k))
    print(f"part carried: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(stored(200000 * k))
    print(f"part stored: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(one_class(200000 * k))
    print(f"part one_class: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(two_classes(200000 * k))
    print(f"part two_classes: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(tuples(200000 * k))
    print(f"part tuples: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(six_branches(200000 * k))
    print(f"part six_branches: {time.perf_counter() - t:.4f} s", file=sys.stderr)


main()

# SPDX-License-Identifier: MIT
"""Programs whose indexes only relations between values prove (docs/design/relations.md): each part
timed on stderr, its result on stdout, the same under CPython.

    python bench/relations/index.py [scale]
"""
import sys
import time


def lcg(n: int, seed: int) -> list[int]:
    xs = [0] * n
    x = seed
    for i in range(n):
        x = (x * 1103515245 + 12345) & 0x7FFFFFFF
        xs[i] = x % 1000003
    return xs


def bisect(xs: list[int], x: int) -> int:
    lo = 0
    hi = len(xs)
    while lo < hi:
        mid = (lo + hi) // 2
        if xs[mid] < x:
            lo = mid + 1
        else:
            hi = mid
    return lo


def searches(xs: list[int], ys: list[int]) -> int:
    t = 0
    for y in ys:
        t += bisect(xs, y)
    return t


def insertion_sort(xs: list[int]) -> None:
    for i in range(1, len(xs)):
        x = xs[i]
        j = i - 1
        while j >= 0 and xs[j] > x:
            xs[j + 1] = xs[j]
            j -= 1
        xs[j + 1] = x


def heap_sort(xs: list[int]) -> None:
    n = len(xs)
    for start in range(n // 2 - 1, -1, -1):
        sift_down(xs, start, n)
    for end in range(n - 1, 0, -1):
        x = xs[0]
        xs[0] = xs[end]
        xs[end] = x
        sift_down(xs, 0, end)


def sift_down(xs: list[int], start: int, n: int) -> None:
    if start < 0 or n > len(xs):
        return
    i = start
    while 2 * i + 1 < n:
        child = 2 * i + 1
        if child + 1 < n and xs[child + 1] > xs[child]:
            child += 1
        if xs[i] >= xs[child]:
            return
        x = xs[i]
        xs[i] = xs[child]
        xs[child] = x
        i = child


def merge_sort(xs: list[int]) -> list[int]:
    if len(xs) < 2:
        return xs
    mid = len(xs) // 2
    a = merge_sort(xs[:mid])
    b = merge_sort(xs[mid:])
    out = [0] * len(xs)
    i = 0
    j = 0
    k = 0
    while i < len(a) and j < len(b):
        if a[i] <= b[j]:
            out[k] = a[i]
            i += 1
        else:
            out[k] = b[j]
            j += 1
        k += 1
    while i < len(a) and k < len(out):
        out[k] = a[i]
        i += 1
        k += 1
    while j < len(b) and k < len(out):
        out[k] = b[j]
        j += 1
        k += 1
    return out


def sieve(n: int) -> int:
    prime = [True] * (n + 1)
    i = 2
    while i * i <= n:
        if i < len(prime) and prime[i]:
            j = i * i
            while j <= n:
                if 0 <= j < len(prime):
                    prime[j] = False
                j += i
        i += 1
    count = 0
    for k in range(2, len(prime)):
        if prime[k]:
            count += 1
    return count


def knapsack(weights: list[int], room: int) -> int:
    best = [0] * (room + 1)
    for w in weights:
        for r in range(room, w - 1, -1):
            if r >= w >= 0:
                v = best[r - w] + w
                if v > best[r]:
                    best[r] = v
    return best[-1]


def lcs(a: list[int], b: list[int]) -> int:
    row = [0] * (len(b) + 1)
    for i in range(len(a)):
        last = 0
        for j in range(len(b)):
            keep = row[j + 1]
            if a[i] == b[j]:
                row[j + 1] = last + 1
            elif row[j] > keep:
                row[j + 1] = row[j]
            last = keep
    return row[len(b)]


def histogram(xs: list[int]) -> int:
    counts = [0] * 256
    for x in xs:
        counts[x & 255] += 1
    best = 0
    for i in range(256):
        if counts[i] > counts[best]:
            best = i
    return best


def pairs(xs: list[int], total: int) -> int:
    found = 0
    i = 0
    j = len(xs) - 1
    while i < j:
        s = xs[i] + xs[j]
        if s == total:
            found += 1
        if s < total:
            i += 1
        else:
            j -= 1
    return found


def report(name: str, start: float) -> None:
    print(f"{name}: {time.perf_counter() - start:.4f} s", file=sys.stderr)


def main() -> None:
    scale = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    xs = lcg(20000 * scale, 7)
    t = time.perf_counter()
    done = merge_sort(xs)
    report("merge_sort", t)
    t = time.perf_counter()
    heap = xs[:]
    heap_sort(heap)
    report("heap_sort", t)
    print(heap == done)
    t = time.perf_counter()
    print(searches(done, xs))
    report("bisect", t)
    t = time.perf_counter()
    small = xs[:3000]
    insertion_sort(small)
    print(small[0], small[-1])
    report("insertion_sort", t)
    t = time.perf_counter()
    print(sieve(200000 * scale))
    report("sieve", t)
    t = time.perf_counter()
    print(knapsack([1 + x % 90 for x in xs[:100]], 2000 * scale))
    report("knapsack", t)
    t = time.perf_counter()
    print(lcs([x % 7 for x in xs[:1500]], [x % 7 for x in xs[1500:3000]]))
    report("lcs", t)
    t = time.perf_counter()
    n = 0
    for _ in range(20):
        n += histogram(xs)
    print(n)
    report("histogram", t)
    t = time.perf_counter()
    n = 0
    for k in range(100):
        n += pairs(done, 1000003 + k)
    print(n)
    report("two_pointers", t)


if __name__ == "__main__":
    main()

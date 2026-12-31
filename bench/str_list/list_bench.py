# SPDX-License-Identifier: MIT
"""Small lists and tuples, 0 to 8 ints: made, appended to, walked; ns per container (bench/str_list/README.md).
"""
from __future__ import annotations

from time import perf_counter

N = 300000

def lit_0() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        ring[i & 63] = []
    return len(ring[63])


def app_0() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        xs: list[int] = []
        ring[i & 63] = xs
    return len(ring[63])


def walk_0() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def lit_1() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        ring[i & 63] = [i + 0]
    return len(ring[63])


def app_1() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        xs: list[int] = []
        xs.append(i + 0)
        ring[i & 63] = xs
    return len(ring[63])


def walk_1() -> int:
    ring: list[list[int]] = [[0] for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def tup_1() -> int:
    ring: list[tuple[int]] = [(0,) for _ in range(64)]
    for i in range(N):
        ring[i & 63] = (i + 0,)
    return ring[63][0]


def twalk_1() -> int:
    ring: list[tuple[int]] = [(0,) for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def lit_2() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        ring[i & 63] = [i + 0, i + 1]
    return len(ring[63])


def app_2() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        xs: list[int] = []
        xs.append(i + 0)
        xs.append(i + 1)
        ring[i & 63] = xs
    return len(ring[63])


def walk_2() -> int:
    ring: list[list[int]] = [[0, 1] for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def tup_2() -> int:
    ring: list[tuple[int, int]] = [(0, 0) for _ in range(64)]
    for i in range(N):
        ring[i & 63] = (i + 0, i + 1)
    return ring[63][0]


def twalk_2() -> int:
    ring: list[tuple[int, int]] = [(0, 0) for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def lit_3() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        ring[i & 63] = [i + 0, i + 1, i + 2]
    return len(ring[63])


def app_3() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        xs: list[int] = []
        xs.append(i + 0)
        xs.append(i + 1)
        xs.append(i + 2)
        ring[i & 63] = xs
    return len(ring[63])


def walk_3() -> int:
    ring: list[list[int]] = [[0, 1, 2] for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def tup_3() -> int:
    ring: list[tuple[int, int, int]] = [(0, 0, 0) for _ in range(64)]
    for i in range(N):
        ring[i & 63] = (i + 0, i + 1, i + 2)
    return ring[63][0]


def twalk_3() -> int:
    ring: list[tuple[int, int, int]] = [(0, 0, 0) for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def lit_4() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        ring[i & 63] = [i + 0, i + 1, i + 2, i + 3]
    return len(ring[63])


def app_4() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        xs: list[int] = []
        xs.append(i + 0)
        xs.append(i + 1)
        xs.append(i + 2)
        xs.append(i + 3)
        ring[i & 63] = xs
    return len(ring[63])


def walk_4() -> int:
    ring: list[list[int]] = [[0, 1, 2, 3] for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def tup_4() -> int:
    ring: list[tuple[int, int, int, int]] = [(0, 0, 0, 0) for _ in range(64)]
    for i in range(N):
        ring[i & 63] = (i + 0, i + 1, i + 2, i + 3)
    return ring[63][0]


def twalk_4() -> int:
    ring: list[tuple[int, int, int, int]] = [(0, 0, 0, 0) for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def lit_5() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        ring[i & 63] = [i + 0, i + 1, i + 2, i + 3, i + 4]
    return len(ring[63])


def app_5() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        xs: list[int] = []
        xs.append(i + 0)
        xs.append(i + 1)
        xs.append(i + 2)
        xs.append(i + 3)
        xs.append(i + 4)
        ring[i & 63] = xs
    return len(ring[63])


def walk_5() -> int:
    ring: list[list[int]] = [[0, 1, 2, 3, 4] for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def tup_5() -> int:
    ring: list[tuple[int, int, int, int, int]] = [(0, 0, 0, 0, 0) for _ in range(64)]
    for i in range(N):
        ring[i & 63] = (i + 0, i + 1, i + 2, i + 3, i + 4)
    return ring[63][0]


def twalk_5() -> int:
    ring: list[tuple[int, int, int, int, int]] = [(0, 0, 0, 0, 0) for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def lit_6() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        ring[i & 63] = [i + 0, i + 1, i + 2, i + 3, i + 4, i + 5]
    return len(ring[63])


def app_6() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        xs: list[int] = []
        xs.append(i + 0)
        xs.append(i + 1)
        xs.append(i + 2)
        xs.append(i + 3)
        xs.append(i + 4)
        xs.append(i + 5)
        ring[i & 63] = xs
    return len(ring[63])


def walk_6() -> int:
    ring: list[list[int]] = [[0, 1, 2, 3, 4, 5] for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def tup_6() -> int:
    ring: list[tuple[int, int, int, int, int, int]] = [(0, 0, 0, 0, 0, 0) for _ in range(64)]
    for i in range(N):
        ring[i & 63] = (i + 0, i + 1, i + 2, i + 3, i + 4, i + 5)
    return ring[63][0]


def twalk_6() -> int:
    ring: list[tuple[int, int, int, int, int, int]] = [(0, 0, 0, 0, 0, 0) for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def lit_7() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        ring[i & 63] = [i + 0, i + 1, i + 2, i + 3, i + 4, i + 5, i + 6]
    return len(ring[63])


def app_7() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        xs: list[int] = []
        xs.append(i + 0)
        xs.append(i + 1)
        xs.append(i + 2)
        xs.append(i + 3)
        xs.append(i + 4)
        xs.append(i + 5)
        xs.append(i + 6)
        ring[i & 63] = xs
    return len(ring[63])


def walk_7() -> int:
    ring: list[list[int]] = [[0, 1, 2, 3, 4, 5, 6] for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def tup_7() -> int:
    ring: list[tuple[int, int, int, int, int, int, int]] = [(0, 0, 0, 0, 0, 0, 0) for _ in range(64)]
    for i in range(N):
        ring[i & 63] = (i + 0, i + 1, i + 2, i + 3, i + 4, i + 5, i + 6)
    return ring[63][0]


def twalk_7() -> int:
    ring: list[tuple[int, int, int, int, int, int, int]] = [(0, 0, 0, 0, 0, 0, 0) for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def lit_8() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        ring[i & 63] = [i + 0, i + 1, i + 2, i + 3, i + 4, i + 5, i + 6, i + 7]
    return len(ring[63])


def app_8() -> int:
    ring: list[list[int]] = [[] for _ in range(64)]
    for i in range(N):
        xs: list[int] = []
        xs.append(i + 0)
        xs.append(i + 1)
        xs.append(i + 2)
        xs.append(i + 3)
        xs.append(i + 4)
        xs.append(i + 5)
        xs.append(i + 6)
        xs.append(i + 7)
        ring[i & 63] = xs
    return len(ring[63])


def walk_8() -> int:
    ring: list[list[int]] = [[0, 1, 2, 3, 4, 5, 6, 7] for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def tup_8() -> int:
    ring: list[tuple[int, int, int, int, int, int, int, int]] = [(0, 0, 0, 0, 0, 0, 0, 0) for _ in range(64)]
    for i in range(N):
        ring[i & 63] = (i + 0, i + 1, i + 2, i + 3, i + 4, i + 5, i + 6, i + 7)
    return ring[63][0]


def twalk_8() -> int:
    ring: list[tuple[int, int, int, int, int, int, int, int]] = [(0, 0, 0, 0, 0, 0, 0, 0) for _ in range(64)]
    t = 0
    for i in range(N):
        for x in ring[i & 63]:
            t += x
        t += 1
    return t


def main() -> None:
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = lit_0()
        best = min(best, perf_counter() - start)
    print(f"lit int 0 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = app_0()
        best = min(best, perf_counter() - start)
    print(f"app int 0 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = walk_0()
        best = min(best, perf_counter() - start)
    print(f"walk int 0 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = lit_1()
        best = min(best, perf_counter() - start)
    print(f"lit int 1 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = app_1()
        best = min(best, perf_counter() - start)
    print(f"app int 1 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = walk_1()
        best = min(best, perf_counter() - start)
    print(f"walk int 1 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = tup_1()
        best = min(best, perf_counter() - start)
    print(f"tup int 1 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = twalk_1()
        best = min(best, perf_counter() - start)
    print(f"twalk int 1 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = lit_2()
        best = min(best, perf_counter() - start)
    print(f"lit int 2 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = app_2()
        best = min(best, perf_counter() - start)
    print(f"app int 2 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = walk_2()
        best = min(best, perf_counter() - start)
    print(f"walk int 2 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = tup_2()
        best = min(best, perf_counter() - start)
    print(f"tup int 2 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = twalk_2()
        best = min(best, perf_counter() - start)
    print(f"twalk int 2 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = lit_3()
        best = min(best, perf_counter() - start)
    print(f"lit int 3 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = app_3()
        best = min(best, perf_counter() - start)
    print(f"app int 3 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = walk_3()
        best = min(best, perf_counter() - start)
    print(f"walk int 3 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = tup_3()
        best = min(best, perf_counter() - start)
    print(f"tup int 3 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = twalk_3()
        best = min(best, perf_counter() - start)
    print(f"twalk int 3 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = lit_4()
        best = min(best, perf_counter() - start)
    print(f"lit int 4 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = app_4()
        best = min(best, perf_counter() - start)
    print(f"app int 4 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = walk_4()
        best = min(best, perf_counter() - start)
    print(f"walk int 4 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = tup_4()
        best = min(best, perf_counter() - start)
    print(f"tup int 4 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = twalk_4()
        best = min(best, perf_counter() - start)
    print(f"twalk int 4 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = lit_5()
        best = min(best, perf_counter() - start)
    print(f"lit int 5 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = app_5()
        best = min(best, perf_counter() - start)
    print(f"app int 5 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = walk_5()
        best = min(best, perf_counter() - start)
    print(f"walk int 5 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = tup_5()
        best = min(best, perf_counter() - start)
    print(f"tup int 5 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = twalk_5()
        best = min(best, perf_counter() - start)
    print(f"twalk int 5 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = lit_6()
        best = min(best, perf_counter() - start)
    print(f"lit int 6 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = app_6()
        best = min(best, perf_counter() - start)
    print(f"app int 6 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = walk_6()
        best = min(best, perf_counter() - start)
    print(f"walk int 6 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = tup_6()
        best = min(best, perf_counter() - start)
    print(f"tup int 6 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = twalk_6()
        best = min(best, perf_counter() - start)
    print(f"twalk int 6 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = lit_7()
        best = min(best, perf_counter() - start)
    print(f"lit int 7 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = app_7()
        best = min(best, perf_counter() - start)
    print(f"app int 7 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = walk_7()
        best = min(best, perf_counter() - start)
    print(f"walk int 7 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = tup_7()
        best = min(best, perf_counter() - start)
    print(f"tup int 7 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = twalk_7()
        best = min(best, perf_counter() - start)
    print(f"twalk int 7 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = lit_8()
        best = min(best, perf_counter() - start)
    print(f"lit int 8 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = app_8()
        best = min(best, perf_counter() - start)
    print(f"app int 8 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = walk_8()
        best = min(best, perf_counter() - start)
    print(f"walk int 8 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = tup_8()
        best = min(best, perf_counter() - start)
    print(f"tup int 8 {best * 1e9 / N:.2f} {check}")
    best = 1e9
    check = 0
    for _ in range(5):
        start = perf_counter()
        check = twalk_8()
        best = min(best, perf_counter() - start)
    print(f"twalk int 8 {best * 1e9 / N:.2f} {check}")


main()

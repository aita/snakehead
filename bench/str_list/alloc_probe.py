# SPDX-License-Identifier: MIT
"""Objects and bytes a container or a str operation leaves on the heap, with the collector held off (bench/str_list/README.md)."""
from __future__ import annotations

import gc

from snakehead.runtime import heap_info

N = 20000


def start() -> tuple[int, int]:
    gc.freeze()
    return gc.get_freeze_count(), heap_info().used_bytes


def stop(name: str, n: int, before: tuple[int, int], per: int) -> None:
    used = heap_info().used_bytes - before[1]
    gc.freeze()
    print(f"{name} {n} objects {(gc.get_freeze_count() - before[0]) / per:.2f} bytes {used / per:.1f}")


def literal(n: int) -> None:
    empty: list[int] = []
    keep = [empty for _ in range(N)]
    b = start()
    if n == 0:
        for i in range(N):
            keep[i] = []
    if n == 1:
        for i in range(N):
            keep[i] = [i]
    if n == 2:
        for i in range(N):
            keep[i] = [i, i]
    if n == 4:
        for i in range(N):
            keep[i] = [i, i, i, i]
    if n == 5:
        for i in range(N):
            keep[i] = [i, i, i, i, i]
    if n == 8:
        for i in range(N):
            keep[i] = [i, i, i, i, i, i, i, i]
    stop("literal", n, b, N)


def appended(n: int) -> None:
    empty: list[int] = []
    keep = [empty for _ in range(N)]
    b = start()
    for i in range(N):
        xs: list[int] = []
        for k in range(n):
            xs.append(k)
        keep[i] = xs
    stop("append", n, b, N)


def strs(unit: str, n: int) -> None:
    s = (unit * n)[:n]
    empty: list[int] = []
    b = start()
    t = 0
    for c in s:
        t += ord(c)
    stop("for_c_" + ("ascii" if unit == "a" else "ja"), n, b, n)
    b = start()
    for i in range(n):
        t += ord(s[i])
    stop("ord_s_i_" + ("ascii" if unit == "a" else "ja"), n, b, n)
    assert t > 0 and not empty


def main() -> None:
    gc.disable()
    for n in [0, 1, 2, 4, 5, 8]:
        literal(n)
        appended(n)
    for unit in ["a", "あ"]:
        strs(unit, 10000)


main()

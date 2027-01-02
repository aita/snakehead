# SPDX-License-Identifier: MIT
"""Typed code that reads, changes and keeps the dict it is given."""
from collections.abc import Callable
from typing import Any


def total(d: dict[str, Any]) -> int:
    n = 0
    for k in d:
        n += len(k)
    for v in d.values():
        if isinstance(v, int):
            n += v
    for k, v in d.items():
        if isinstance(v, str):
            n += len(k) + len(v)
    return n


def fill(d: dict[str, Any], key: str) -> None:
    d[key] = 1
    d["list"] = [1]
    if "gone" in d:
        del d["gone"]


def show(x: Any) -> str:
    if isinstance(x, int):
        return str(x)
    if isinstance(x, str):
        return x
    return "other"


def ops(d: dict[str, Any]) -> None:
    print(len(d), show(d.get("a", 0)), show(d.get("zz", 1)), show(d.setdefault("s", 8)), show(d.pop("s")), show(d.pop("zz", 0)))
    d.update({"u": 1, "v": 2})
    other = d.copy()
    other["w"] = 3
    d.update(other)
    more: dict[str, Any] = {"x": 4}
    d.update(more)
    print(sorted(d), list(d.keys())[:2], list(reversed(d))[:2])
    k, v = d.popitem()
    print(k, show(v))
    again: dict[str, Any] = {**d, "z": 0}
    print(len(again), bool(d), "u" in d)
    for item in d.items():
        print(item[0], show(item[1]))


def missing(d: dict[str, Any]) -> str:
    try:
        d["nope"]
    except KeyError as e:
        return repr(e)
    return "?"


def meanwhile(d: dict[str, Any], f: Callable[[], Any]) -> int:
    f()
    d["after"] = 1
    return len(d)


def maybe(d: dict[str, Any] | None) -> int:
    if d is None:
        return -1
    d["maybe"] = 1
    return len(d)


def same(d: dict[str, Any]) -> dict[str, Any]:
    return d


def nested(v: Any) -> int:
    if isinstance(v, dict):
        s = v["s"]
        if isinstance(s, dict):
            s["n"] = 3
        v["m"] = 4
        return len(v)
    return 0


def pair(t: tuple[dict[str, Any], int]) -> int:
    t[0]["pair"] = t[1]
    return len(t[0])


class Box:
    def __init__(self, d: dict[str, Any]) -> None:
        self.d = d

    def put(self, k: str, v: Any) -> None:
        self.d[k] = v


def put(d: dict[str, int], key: str) -> None:
    d[key] = 1


def add(s: set[int], x: int) -> None:
    s.add(x)


def first_up(xs: list[int]) -> int:
    xs[0] += 1
    xs.append(-1)
    return len(xs)


def ordered(xs: list[str]) -> None:
    xs.sort()


class Keeps:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def put(self, x: int) -> None:
        self.xs.append(x)

    def size(self) -> int:
        return len(self.xs)


def summed(xs: list[int]) -> int:
    n = 0
    for x in xs:
        n += x
    return n

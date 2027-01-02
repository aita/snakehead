# SPDX-License-Identifier: MIT
# snakehead: mode=snakehead
"""Functions of typed code that change a list in the dict that they are given, or add a key, or only read."""


def ints(x: dict[str, list[int]]) -> int:
    x["a"].append(9)
    return len(x["a"])


def floats(x: dict[str, list[float]]) -> int:
    x["a"].append(9.0)
    return len(x["a"])


def strs(x: dict[str, list[str]]) -> int:
    x["a"].append("z")
    return len(x["a"])


def nested(x: dict[str, dict[str, list[int]]]) -> int:
    x["a"]["b"].append(9)
    return len(x["a"]["b"])


def maybe(x: dict[str, list[int]] | None) -> int:
    if x is None:
        return 0
    x["a"].append(9)
    return len(x["a"])


def either(x: dict[str, list[int]] | int) -> int:
    if isinstance(x, int):
        return x
    x["a"].append(9)
    return len(x["a"])


def keyed(x: dict[int, list[int]]) -> int:
    x[1].append(9)
    return len(x[1])


def back(x: dict[str, list[int]]) -> int:
    xs = x["a"]
    xs.append(9)
    x["a"] = xs
    return len(x["a"])


def total(x: dict[str, list[int]]) -> int:
    return sum(x["a"]) + len(x["a"])


def copied(x: dict[str, list[int]]) -> list[int]:
    ys = list(x["a"])
    ys.append(5)
    return ys


def one_more(x: dict[str, int]) -> int:
    x["a"] += 1
    return x["a"]


class Takes:
    def ints(self, x: dict[str, list[int]]) -> int:
        x["a"].append(9)
        return len(x["a"])

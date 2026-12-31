# SPDX-License-Identifier: MIT
"""A loop's variable that holds a tuple, unpacked as the body's first statement and read again after it."""


def of_dict(d: dict[str, int]) -> list[tuple[str, int]]:
    out: list[tuple[str, int]] = []
    for t in d.items():
        k, v = t
        if v > 1 and k != "":
            out.append(t)
    return out


def of_list(xs: list[tuple[int, str]]) -> int:
    total = 0
    for t in xs:
        n, s = t
        total += n * len(s) + t[0]
    return total


def of_enumerate(xs: list[str]) -> list[str]:
    out: list[str] = []
    for t in enumerate(xs):
        i, x = t
        out.append(f"{i}{x}{t[1]}{t}")
    return out


def of_zip(xs: list[int], ys: list[float]) -> float:
    total = 0.0
    for t in zip(xs, ys):
        x, y = t
        total += x * y
        t = (x + 1, y)
        total += t[0]
    return total


def after(xs: list[tuple[int, int]]) -> tuple[int, int]:
    t = (0, 0)
    for t in xs:
        a, b = t
        if a > b:
            break
    return t


def not_read(d: dict[str, int]) -> int:
    total = 0
    for t in d.items():
        k, v = t
        total += v + len(k)
    return total


def main() -> None:
    d = {"a": 1, "bc": 2, "def": 3}
    print(of_dict(d))
    print(of_list([(1, "x"), (2, "yz")]))
    print(of_enumerate(["p", "q"]))
    print(of_zip([1, 2], [0.5, 1.5]))
    print(after([(1, 2), (4, 3), (5, 6)]))
    print(not_read(d))


if __name__ == "__main__":
    main()

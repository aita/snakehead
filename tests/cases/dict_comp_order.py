# SPDX-License-Identifier: MIT
"""A dict comprehension evaluates an item's key before its value; `d[k] = v` its value first."""


def f(s: str, x: int) -> int:
    print(s, x)
    return x


def main() -> None:
    print({f("k", i): f("v", i) for i in range(2)})
    d: dict[int, int] = {}
    d[f("key", 1)] = f("value", 2)
    print(d)


if __name__ == "__main__":
    main()

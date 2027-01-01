# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""None put into a set of objects that typed code holds: refused where the program is compiled to C++, taken as in CPython on the VM"""
from __future__ import annotations


class Animal:
    def __init__(self, n: str) -> None:
        self.n = n


class Zoo:
    def __init__(self) -> None:
        self.some: set[Animal] = {Animal("a")}


def ior(s, x):
    s |= x


CASES = {
    "add": lambda z: z.some.add(None),
    "update": lambda z: z.some.update([None]),
    "ior": lambda z: ior(z.some, {None}),
    "field": lambda z: setattr(z, "some", {None}),
}


def main() -> None:
    for name, f in CASES.items():
        z = Zoo()
        try:
            f(z)
            print(name, len(z.some))
        except TypeError:
            print(name, "refused")


if __name__ == "__main__":
    main()

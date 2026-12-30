# SPDX-License-Identifier: MIT
"""What @dataclass cannot be on, in a loaded module: each a TypeError (or CPython's own error)."""
from dataclasses import dataclass

import derive_data_api as data


def after():
    @dataclass
    class After(data.Counted):
        b: int = 1


def var():
    @dataclass
    class Var(data.Scaled):
        b: int = 1


def frozen():
    @dataclass
    class Frozen(data.Fixed):
        b: int = 1


def order():
    @dataclass
    class Order(data.Item):
        b: int


def missing():
    @dataclass
    class Missing(data.Named):
        b: int = 1

    Missing()


def main():
    for f in (after, var, frozen, order, missing):
        try:
            f()
        except (TypeError, ValueError) as e:
            print(f"{f.__name__}: {e}")
        else:
            print(f"{f.__name__}: nothing")

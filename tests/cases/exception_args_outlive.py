# SPDX-License-Identifier: MIT
# What the args of an exception hold outlives the function that raised it.
import sys


class K:
    def __init__(self, n: int) -> None:
        self.n = n


class Own(Exception):
    def __init__(self, k: K, m: int) -> None:
        self.m = k.n + m


class Sup(Exception):
    def __init__(self, k: K) -> None:
        super().__init__(k, 1)


class Bare(Exception):
    pass


class Sub(Own):
    pass


def f(i: int, how: int) -> None:
    if how == 0: raise ValueError(K(i))
    if how == 1: raise ValueError("x", K(i))
    if how == 2: raise Own(K(i), 2)
    if how == 3: raise Sup(K(i))
    if how == 4: raise Bare(K(i))
    if how == 5: raise Sub(K(i), 3)
    if how == 6: raise KeyError([K(i)])
    if how == 7:
        k = K(i)
        raise RuntimeError(k)
    if how == 8: raise StopIteration(K(i))
    if how == 9: raise Bare(1, {"a": K(i)})
    if how == 10:
        e = IndexError(K(i))
        raise e


def g(i: int) -> int:
    k = K(i)
    return k.n * 3 + 1 if i < 5 else g(i - 1) + 1


def show(a: object) -> str:
    if isinstance(a, K): return f"K{a.n}"
    if isinstance(a, list): return "list"
    if isinstance(a, dict): return "dict"
    return "other"


def main() -> None:
    for how in range(11):
        for i in range(2):
            try:
                f(i, how)
            except (Exception, StopIteration) as e:
                s = g(30)
                print(how, s, [show(a) for a in e.args])


main()

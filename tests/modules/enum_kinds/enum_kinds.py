# SPDX-License-Identifier: MIT
from dk import K, S, pick


def f(n: int) -> int:
    return n * 2


def g(s: str) -> str:
    return s + "!"


def main() -> None:
    n: int = K.A
    print(n, f(K.B), g(S.X))
    k = pick(2)
    if isinstance(k, K):
        print(f(k), k.name, k is K.B)
    if K.A == 1:
        print("one")
    if K.B > 1:
        print("more", [10, 20, 30][K.B])
    print(K.B.name, int(K.B), {1: "a"}[K.A])


main()

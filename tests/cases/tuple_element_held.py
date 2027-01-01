# SPDX-License-Identifier: MIT
"""An element of a tuple that is made where it is used, held for a with statement or gone over by a loop: the tuple ends before
the body runs."""


class Held:
    def __init__(self, n: int) -> None:
        self.n = n

    def __enter__(self) -> int:
        print("in", self.n)
        return self.n

    def __exit__(self, *args: object) -> None:
        print("out", self.n)


def pair(n: int) -> tuple[list[str], dict[str, int]]:
    return [f"a{n}", f"b{n}"], {f"k{n}": n}


def main() -> None:
    with (Held(1), Held(2))[0] as a, (Held(3), 4, "x")[0] as b:
        print(a + b)
    for s in pair(5)[0]:
        print(s, [0] * 3)
    for s in ([s + "!" for s in pair(6)[0]], 7)[0]:
        print(s, [0] * 3)
    for k, v in pair(8)[1].items():
        print(k, v)
    print([s for s in pair(9)[0]], sum(len(s) for s in pair(10)[0]))


main()

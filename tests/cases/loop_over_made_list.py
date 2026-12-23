# SPDX-License-Identifier: MIT
"""A for loop over a container an operator makes (xs + ys, xs * 2, a | b), which nothing else
holds while the body allocates: the collector must keep it (corpus_test --stress)."""


class Item:
    def __init__(self, n: int) -> None:
        self.n = n


def show(item: Item) -> str:
    return f"item {item.n}"


def main() -> None:
    xs = [Item(1), Item(2)]
    ys = [Item(3), Item(4)]
    for item in xs + ys:
        print(show(item))
    for item in xs * 2:
        print(show(item))
    for item in xs if len(ys) > 5 else ys + xs:
        print(show(item))
    for name in sorted({"a", "b"} | {"c"}):
        print(name + "!")


if __name__ == "__main__":
    main()

# A dict that changes while a generator, or a loop over a generator, walks it: nothing after the loop runs.
from collections.abc import Iterator


def gen(d: dict[int, str]) -> Iterator[str]:
    for v in d.values():
        yield v
    print("after the values")
    yield "more"


def keys(d: dict[int, str]) -> Iterator[int]:
    for k in d:
        yield k
    print("after the keys")


def items(d: dict[int, str]) -> Iterator[int]:
    for k, v in d.items():
        yield k
    print("after the items")


def twice(k: int) -> Iterator[int]:
    yield k
    yield k


def pairs(d: dict[int, str]) -> Iterator[int]:
    for k in d:
        yield from twice(k)
    print("after the pairs")


def grower(d: dict[int, str]) -> Iterator[int]:
    d[len(d) + 1000] = "new"
    yield 1


def walks(d: dict[int, str]) -> None:
    for k in d:
        for i in grower(d):
            print(k, i)
    print("after the walk")


def main() -> None:
    e = {1: "a", 2: "b"}
    try:
        for v in gen(e):
            print(v)
            e[len(e) + 5] = "c"
    except RuntimeError as x:
        print(x)
    for g in (keys(e), items(e), pairs(e)):
        n = 0
        try:
            for k in g:
                n += 1
                if n == 2:
                    e[len(e) + 50] = "c"
        except RuntimeError as x:
            print(n, x)
    try:
        walks(e)
    except RuntimeError as x:
        print(x)
    print(list(keys({1: "x", 2: "y"})))


main()

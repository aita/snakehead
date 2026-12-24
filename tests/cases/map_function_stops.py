# A StopIteration that map()'s or filter()'s function raises ends the iterator, as it does in CPython;
# one raised in a comprehension goes on.
from collections.abc import Iterator


def one() -> Iterator[int]:
    yield 1


def stop(x: int) -> int:
    if x == 3:
        raise StopIteration
    return x * 10


def keep(x: int) -> bool:
    if x == 3:
        raise StopIteration
    return True


def main() -> None:
    xs = [1, 2, 3, 4]
    g = one()
    print(list(map(lambda _: next(g), xs)))
    print(list(map(stop, xs)))
    print(list(filter(keep, xs)))
    print(dict(zip(map(stop, xs), xs)))
    print(list(zip(xs, map(stop, xs))))
    print(list(enumerate(map(stop, xs))))
    print(sum(map(stop, xs)), max(map(stop, xs)), sorted(map(stop, xs)))
    print([x for x in map(stop, xs)])
    for x in map(stop, xs):
        print(x)
    it = map(stop, xs)
    print(next(it), next(it), next(it, -1))
    a, *b = map(stop, xs)
    print(a, b)
    try:
        print([stop(x) for x in xs])
    except StopIteration as e:
        print("stop", repr(e))
    print(tuple(map(stop, xs)), ",".join(map(str, map(stop, xs))))


main()

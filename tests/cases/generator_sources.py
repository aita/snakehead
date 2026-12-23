"""A generator typed Generator[Y, S, R] as a source of zip(), map(), enumerate(), filter() and the rest."""
from collections.abc import Generator, Iterator


def c(n: int) -> Generator[int, None, None]:
    for i in range(n):
        yield i


def s(n: int) -> Generator[str, None, None]:
    for i in range(n):
        yield str(i)


print(max(c(3)), min(c(3)), sum(c(4)))
print(list(zip(c(2), s(2))), list(zip(s(2), c(3), c(3))))
print(list(enumerate(s(2))), sorted(c(3), reverse=True), sorted(c(3), key=lambda x: -x))
print(list(map(lambda x: x + 1, c(3))), list(filter(lambda x: x > 1, c(4))))
print(any(x > 1 for x in c(3)), all(x > 1 for x in c(3)), "".join(s(4)), tuple(c(3)), len(set(c(3))))
print(max(c(3), key=lambda x: -x), max(c(0), default=9), dict(zip(s(2), c(2))))
xs = [9]
xs.extend(list(c(2)))
print(xs, dict(enumerate(c(2))))
print(next(iter(c(3))), list(iter(c(2))), 0, min(s(3)))
a: Generator[int, None, None] = c(2)
b: Generator[str, None, None] = s(2)
print([x for x in zip(a, b)])
print(list(map(lambda x: x * 2, c(2))), list(enumerate(c(2), 5)), list(filter(None, c(3))))
d: Generator[int, None, None] = c(3)
for i, w in enumerate(d):
    print(i, w)
e: Generator[int, None, None] = c(3)
print(list(map(lambda x, y: str(x) + y, e, s(5))))


def one() -> list[int]:
    return [7, 8]


held: Iterator[int] = c(3)
print(list(map(lambda x, y: x + y, held, one())), next(held, -1))
held = c(3)
print(list(zip(held, one(), c(2))), list(held))

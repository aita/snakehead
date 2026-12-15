# SPDX-License-Identifier: MIT
from collections.abc import Generator, Iterator


def count_up(n: int) -> Iterator[int]:
    i = 0
    while i < n:
        yield i
        i += 1


def squares(xs: list[int]) -> Iterator[int]:
    for x in xs:
        yield x * x


def words(text: str) -> Iterator[str]:
    w = ""
    for c in text:
        if c == " ":
            if w != "":
                yield w
            w = ""
        else:
            w += c
    if w != "":
        yield w


def fib() -> Iterator[int]:
    a = 0
    b = 1
    while True:
        yield a
        a, b = b, a + b


def take(n: int) -> list[int]:
    out: list[int] = []
    for x in fib():
        if len(out) == n:
            break
        out.append(x)
    return out


def averager() -> Generator[float, float, int]:
    total = 0.0
    count = 0
    avg = 0.0
    while True:
        x = yield avg
        if x < 0.0:
            return count
        total += x
        count += 1
        avg = total / count


def with_cleanup(n: int) -> Generator[int, None, None]:
    try:
        for i in range(n):
            yield i
    finally:
        print("cleanup", n)


def inner() -> Generator[int, None, str]:
    yield 1
    yield 2
    return "inner done"


def outer() -> Iterator[int]:
    r = yield from inner()
    print("got", r)
    yield 3


def nested(n: int) -> Iterator[int]:
    for i in count_up(n):
        for j in count_up(i):
            yield i * 10 + j


def failing() -> Iterator[int]:
    yield 1
    raise ValueError("bad generator")


def first_even(xs: list[int]) -> int:
    for x in squares(xs):
        if x % 2 == 0:
            return x
    return -1


def catcher() -> Generator[str, None, None]:
    while True:
        try:
            yield "waiting"
        except KeyError as e:
            yield f"caught {e}"


def main() -> None:
    for i in count_up(3):
        print("count", i)
    print([x for x in squares([1, 2, 3])])
    for w in words("  the quick  brown fox "):
        print(w)
    print(take(10))

    g = count_up(2)
    print(next(g))
    print(next(g))
    print(next(g, -1))
    try:
        next(g)
    except StopIteration:
        print("stopped")

    a = averager()
    next(a)
    print(a.send(10.0))
    print(a.send(20.0))
    print(a.send(60.0))
    try:
        a.send(-1.0)
    except StopIteration:
        print("averager done")

    for i in with_cleanup(5):
        if i == 2:
            break
        print("got", i)
    print("after break")
    c = with_cleanup(3)
    print(next(c))
    c.close()
    print("closed")
    c.close()
    for i in with_cleanup(2):
        print("full", i)

    for x in outer():
        print("outer", x)
    print(list(nested(4)))

    f = failing()
    print(next(f))
    try:
        next(f)
    except ValueError as e:
        print("error:", e)
    print(next(f, 99))

    print(first_even([3, 5, 4, 7]))
    print(first_even([1, 3]))

    k = catcher()
    print(next(k))
    print(k.throw(KeyError("x")))
    print(next(k))
    total = 0
    for n in count_up(1000):
        total += n
    print(total)


main()

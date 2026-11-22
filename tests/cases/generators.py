"""Generators as switch-based state machines: yield inside for, while and if,
several yields in one generator, locals kept across yields as fields; loops over
lists, dicts and other generators; try/except/else/finally and with inside a
generator, with or without a yield in the try; an exception leaving a generator."""
from collections.abc import Iterator
from types import TracebackType


class Stop(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


class Scope:
    def __init__(self, name: str) -> None:
        self.name = name

    def __enter__(self) -> "Scope":
        print("enter", self.name)
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        print("exit", self.name, exc is not None)


def squares(n: int) -> Iterator[int]:
    for i in range(n):
        yield i * i


def collatz(n: int) -> Iterator[int]:
    while n != 1:
        yield n
        if n % 2 == 0:
            n = n // 2
        else:
            n = 3 * n + 1
    yield 1


def framed(n: int) -> Iterator[int]:
    yield -1
    for i in range(n):
        if i % 2 == 1:
            continue
        yield i
    yield -2


def loud(words: list[str]) -> Iterator[str]:
    for w in words:
        if w == "":
            continue
        yield w.upper()
        if w == "end":
            break
    words.append("late")


def values(d: dict[str, int]) -> Iterator[int]:
    for k, v in d.items():
        yield v * 10
    for k in d:
        yield len(k)


def shifted(n: int) -> Iterator[int]:
    for s in squares(n):
        yield s + 1


def check(x: int) -> int:
    if x < 0:
        raise Stop(x)
    return x * 2


def positives(xs: list[int]) -> Iterator[int]:
    for x in xs:
        try:
            y = check(x)
        except Stop as e:
            print("skip", e.code)
            continue
        else:
            print("ok", x)
        yield y


def until_zero(xs: list[int]) -> Iterator[int]:
    for x in xs:
        try:
            if x == 0:
                return
            if x > 50:
                break
        finally:
            print("checked", x)
        yield x
    yield -1


def guarded(xs: list[int]) -> Iterator[int]:
    try:
        for x in xs:
            yield check(x)
    except Stop as e:
        print("stopped", e.code)
    else:
        print("all done")
    finally:
        print("finally")
    yield 0


def caught(xs: list[int]) -> Iterator[int]:
    print("start")
    try:
        yield 1
        for x in xs:
            yield check(x)
    except Stop:
        print("caught")
    yield 2


def scoped(n: int) -> Iterator[int]:
    for i in range(n):
        with Scope("step") as sc:
            v = i * 3
            print("in", sc.name, v)
        yield v


def indexed(xs: list[int]) -> Iterator[int]:
    for i in range(len(xs)):
        xs.append(i)
        yield xs[i]
    last = 0
    for j in range(3):
        j = j * 10
        last = j
        yield j
    yield last + 1


def leaky(xs: list[int]) -> Iterator[int]:
    for x in xs:
        yield check(x)


def main() -> None:
    total = 0
    for s in squares(5):
        total += s
    print("squares", total)
    for c in collatz(6):
        print("collatz", c)
    for f in framed(5):
        print("framed", f)
    ws = ["a", "", "end", "b"]
    for w in loud(ws):
        print("loud", w)
    print(ws)
    for v in values({"one": 1, "three": 3}):
        print("value", v)
    for s in shifted(4):
        print("shifted", s)
    for p in positives([3, -1, 4]):
        print("positive", p)
    for u in until_zero([5, 7, 0, 9]):
        print("until", u)
    for u in until_zero([1, 80, 2]):
        print("until", u)
    for g in guarded([1, 2]):
        print("guarded", g)
    for g in guarded([1, -2, 3]):
        print("guarded", g)
    for g in guarded([4, 5]):
        print("guarded", g)
        break
    for k in caught([7, -7, 8]):
        print("caught", k)
    for k in scoped(2):
        print("scoped", k)
    for k in indexed([5, 6]):
        print("indexed", k)
    try:
        for k in leaky([1, -5, 2]):
            print("leaky", k)
    except Stop as e:
        print("leaked", e.code)


if __name__ == "__main__":
    main()

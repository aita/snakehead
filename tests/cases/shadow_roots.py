"""References the shadow stack keeps while compiled code collects (SPEC.md 10, Snakehead 0.2),
each in a place the stress mode found unrooted once (tests/corpus_test.py --stress collects at
every safe point): a generator's body and what it makes between its yields, a with's `as`
value, an except clause's name with an outer exception set aside, a finally, a call's argument
made before another call of the program's code, a standard module's function inside an
expression, an int past 64 bits (a Big on the heap) in a local. Each loop allocates between
its uses, so that a collection runs in between."""
import textwrap
from collections.abc import Iterator
from types import TracebackType


def churn(n: int) -> int:
    t = 0
    for i in range(n):
        xs = [str(i)] * 20
        t += len(xs)
    return t


def chunks(n: int) -> Iterator[list[str]]:
    acc: list[str] = []
    for i in range(n):
        acc.append(str(i) * 2)
        churn(2)
        if len(acc) == 4:
            yield acc
            acc = []
    if acc:
        yield acc


def pairs(n: int) -> Iterator[tuple[str, list[int]]]:
    for i in range(n):
        name = "p" + str(i)
        yield (name, [i] * (i % 5 + 1))


class Resource:
    def __init__(self, name: str) -> None:
        self.name = name
        self.closed = 0

    def __enter__(self) -> list[str]:
        return [self.name + "!"] * 3

    def __exit__(self, kind: type[BaseException] | None, value: BaseException | None,
                 tb: TracebackType | None) -> None:
        self.closed += 1


class Boom(Exception):
    def __init__(self, tag: str) -> None:
        super().__init__(tag)
        self.tag = tag


def inner(i: int) -> int:
    try:
        raise Boom("inner" + str(i))
    except Boom as e:
        return churn(3) + len(e.tag)


def both(a: list[int], b: list[int]) -> int:
    return a[0] + b[-1]


def made(i: int) -> list[int]:
    ys = [i, i + 1]
    churn(1)
    return ys


def generators() -> int:
    total = 0
    for c in chunks(400):
        total += len(c[0]) + len(c[-1])
    for name, xs in pairs(300):
        churn(1)
        total += len(name) + sum(xs)
    g = chunks(40)
    for c in g:
        total += len(c)
    total += sum(len(c) for c in chunks(80))
    return total


def withs() -> int:
    total = 0
    for i in range(200):
        r = Resource(str(i))
        with r as names:
            total += churn(4)
            total += len(names[0]) + len(names)
        with Resource("n" + str(i)) as more:
            total += churn(2) + len(more[2])
        total += r.closed
    return total


def excepts() -> int:
    total = 0
    for i in range(200):
        try:
            raise Boom("outer" + str(i) * 3)
        except Boom as e:
            total += inner(i)
            try:
                raise ValueError("v" + str(i))
            except ValueError as v:
                total += churn(2) + len(str(v))
            finally:
                total += churn(1)
            total += len(e.tag)
    return total


def calls() -> int:
    total = 0
    for i in range(300):
        total += both([i, i, i], made(i))
        total += both(made(i), made(i + 1))
        total += len(str(i) + textwrap.indent("a\nb", "> " + str(i)))
    return total


def big(i: int) -> int:
    churn(1)
    return 3 ** 70 + i


def bigints() -> int:
    total = 0
    for i in range(200):
        x = 2 ** 100 + i
        y = big(i)
        churn(2)
        total += (x * y) % 1000003 + len(str(x)) + len(str(y))
    return total


def dead(n: int, first: Resource) -> int:
    # locals used no more before the function ends (their slots are emptied), some assigned again
    total = len(first.name)
    before = made(n)
    total += len(before)
    for i in range(n):
        a = made(i)
        if i % 3 == 0:
            total += len(a)
            continue
        b = a
        a = made(i + 1)
        total += both(a, b)
        churn(1)
        c = b if i % 2 == 0 else a
        total += churn(1) + len(c)
    before = made(2)
    churn(3)
    return total + len(before)


print(dead(100, Resource("first")))
print(generators())
print(withs())
print(excepts())
print(calls())
print(bigints())

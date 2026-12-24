"""next() of a generator expression: when its default is evaluated, and a StopIteration inside it."""

from collections.abc import Iterator

total = 0


def items() -> list[int]:
    global total
    total += 1
    return []


class Box:
    def __init__(self) -> None:
        self.xs = [1, 2]

    @property
    def changing(self) -> list[int]:
        global total
        total += 10
        return []

    def fresh(self, n: int) -> list[int]:
        return [n]


def fail(x: int) -> int:
    if x == 2:
        raise StopIteration
    return x


def fail_list(n: int) -> list[int]:
    if n:
        raise StopIteration
    return [1, 2, 3]


def fail_gen(n: int) -> Iterator[int]:
    yield fail_list(0)[n]


def say(n: int) -> int:
    print("default", n)
    return n


def pick(xs: list[int], n: int, d: int) -> int:
    return next((x for x in xs if x > n), d)


print(next((x for x in items()), total), total)
box = Box()
print(next((x for x in box.changing), total), total)


class S:
    def __init__(self, n: int) -> None:
        self.n = n


class T(S):
    pass


def defaults(ss: list[S], t: T) -> None:
    print(
        next((s for s in ss if s.n > 5), t).n,
        next((x for x in [1.5] if x > 2), 0),
        next((x for x in [[1]] if len(x) > 1), []),
    )


def main() -> None:
    defaults([S(1)], T(7))
    global total
    b = Box()
    print(next((x for x in b.changing), total), total)
    print(
        next((x for x in items()), total),
        next((x for x in range(total) if x > 100), total),
    )
    print(
        next((x for x in b.xs if x > 5), say(3)),
        next((x for x in b.fresh(4)), say(4)),
        next((i for i in range(len(b.xs)) if i > 7), len(b.xs)),
    )
    print(
        next((i + v for i, v in enumerate(b.xs) if v == 2), -1),
        pick([1], 2, 7),
        next((k for k, v in {"a": 1}.items() if v > 1), str(total)),
    )
    print(next((a for a, c in zip(b.xs, items()) if a == c), total))
    for n in range(4):
        try:
            print(next(x for x in [1, 2, 3] if fail(x) > n))
        except StopIteration:
            print("stop")
        except RuntimeError as e:
            print(
                "runtime", e, type(e.__cause__).__name__, type(e.__context__).__name__
            )
    for n in range(2):
        try:
            print(next((fail(x) for x in fail_list(n)), 9))
        except StopIteration:
            print("stop")
        except RuntimeError as e:
            print("runtime", e)
    print(next((y for x in [5, 6] for y in fail_gen(1) if y + x > 7), 0))
    try:
        print(next((y for x in [5, 6] for y in fail_list(1) if y + x > 7), 0))
    except RuntimeError as e:
        print("runtime", e)
    f = 0.5
    g: float = next((x for x in [f] if x > 1), 0.0)
    print(g)


main()

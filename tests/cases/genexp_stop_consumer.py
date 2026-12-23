"""A StopIteration that is not a generator expression's own: of what takes its elements (__hash__, __eq__,
__bool__), or thrown at a yield whose `except StopIteration` the program wrote."""

from collections.abc import Generator, Iterator
from contextlib import contextmanager


@contextmanager
def swallow() -> Iterator[int]:
    try:
        yield 1
    except StopIteration:
        print("swallowed")


def stop() -> None:
    raise StopIteration


def gen() -> Generator[int, None, None]:
    try:
        yield 1
    except StopIteration:
        print("caught")
        yield 2


class H:
    def __init__(self, n: int, how: str) -> None:
        self.n = n
        self.how = how

    def __hash__(self) -> int:
        if self.how == "hash":
            raise StopIteration
        return 1

    def __eq__(self, o: object) -> bool:
        if self.how == "eq":
            raise StopIteration
        return isinstance(o, H) and o.n == self.n

    def __bool__(self) -> bool:
        if self.how == "bool":
            raise StopIteration
        return self.n > 0

    def check(self) -> "H":
        if self.how == "check":
            raise StopIteration
        return self


def runs(k: int, hs: list[H], d: dict[H, int]) -> str:
    match k:
        case 0:
            return str(len(set(h for h in hs)))
        case 1:
            return str(len(set(h.check() for h in hs)))
        case 2:
            return str(any(h for h in hs))
        case 3:
            return str(all(h.check() for h in hs))
        case 4:
            return str(any(h.check() for h in hs for _ in range(2)))
        case 5:
            return str(sum(h.n for h in hs if h))
        case 6:
            return str(sum(d[h] for h in hs))
        case 7:
            return str(sum(1 for h in hs if h in hs[1:]))
        case 8:
            return str(len({h for h in hs}))
        case _:
            return "end"


def main() -> None:
    with swallow():
        stop()
    g = gen()
    print(next(g), g.throw(StopIteration()))
    for how in ["none", "hash", "eq", "bool", "check"]:
        for k in range(10):
            hs = [H(0, "none"), H(1, how), H(2, how)]
            try:
                print(how, k, runs(k, hs, {H(0, "none"): 1}))
            except StopIteration:
                print(how, k, "stop")
            except RuntimeError as e:
                print(how, k, "runtime", e)
            except KeyError:
                print(how, k, "key")
    z: float | None = next((x for x in [0.5] if x > 1), 4)
    print(z is None)


main()

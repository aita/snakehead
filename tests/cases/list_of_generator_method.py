"""list() and set() of a generator method's call (on self, a local or a module variable), as of a
module generator's."""
from collections.abc import Generator, Iterator


class C:
    def __init__(self) -> None:
        self.n = 3

    def gen(self) -> Generator[int, None, None]:
        yield 1
        yield 2

    def it(self) -> Iterator[str]:
        for i in range(self.n):
            yield str(i)

    def both(self) -> list[int]:
        return list(self.gen()) + [len(set(self.it()))]


def gen() -> Generator[int, None, None]:
    yield 3


def local() -> list[str]:
    c = C()
    return list(c.it())


obj = C()
print(list(obj.gen()), list(gen()), local(), obj.both(), sorted(set(obj.it())))

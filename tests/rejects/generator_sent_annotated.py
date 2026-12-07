# error: 6:5: this gives a int | None, which x cannot hold
from collections.abc import Generator


def summer() -> Generator[int, int, None]:
    x: int = yield 0
    yield x + 1


g = summer()
print(next(g))
print(g.send(1))

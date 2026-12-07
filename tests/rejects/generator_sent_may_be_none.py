# error: 7:11: unsupported operand types int | None and int
from collections.abc import Generator


def summer() -> Generator[int, int, None]:
    x = yield 0
    yield x + 1


g = summer()
print(next(g))
print(g.send(1))

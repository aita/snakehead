# error: 12:9: expected int, got None
from collections.abc import Generator


def g() -> Generator[int, int, None]:
    x = yield 1
    print(x)


it = g()
next(it)
it.send(None)

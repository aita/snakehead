# error: 7:18: a @contextmanager function annotated Generator[int, str, None] is not supported yet
from collections.abc import Generator
from contextlib import contextmanager


@contextmanager
def numbers() -> Generator[int, str, None]:
    x = yield 1
    print(x)

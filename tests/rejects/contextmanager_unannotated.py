# error: 6:1: a @contextmanager function needs its result annotated -> Iterator[T]
import contextlib


@contextlib.contextmanager
def numbers():
    yield 1


with numbers() as n:
    print(n)

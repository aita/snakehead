# error: 12:5: yield in an except clause is not supported yet
from collections.abc import Iterator


class Oops(Exception):
    pass


def g(n: int) -> Iterator[int]:
    try:
        yield n
    except Oops:
        yield -1

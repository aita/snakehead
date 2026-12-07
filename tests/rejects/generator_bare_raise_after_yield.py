# error: 10:9: a bare raise in a generator's except clause without a name (or finally) that yields is not supported yet: a resumed generator does not get back the exception it handles until C3 (name it: except E as e, then raise e)
from collections.abc import Iterator


def numbers() -> Iterator[int]:
    try:
        raise KeyError("k")
    except KeyError:
        yield 1
        raise


for n in numbers():
    print(n)

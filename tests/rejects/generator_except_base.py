# error: 8:5: except BaseException around a yield is not supported (closing the generator raises GeneratorExit there)
from collections.abc import Iterator


def g(n: int) -> Iterator[int]:
    try:
        yield n
    except BaseException:
        print("caught")

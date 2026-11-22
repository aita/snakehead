# error: 18:5: a with block around a yield in a generator is not supported yet
from collections.abc import Iterator
from types import TracebackType


class Scope:
    def __enter__(self) -> "Scope":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        pass


def g(n: int) -> Iterator[int]:
    for i in range(n):
        print(i)
    with Scope():
        yield n

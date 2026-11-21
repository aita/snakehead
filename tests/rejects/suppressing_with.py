# error: 17:12: x may be used before it is assigned
from types import TracebackType


class Quiet:
    def __enter__(self) -> "Quiet":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> bool:
        return True


def f() -> int:
    with Quiet():
        x = 1
    return x

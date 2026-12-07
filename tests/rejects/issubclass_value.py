# error: 11:48: issubclass() takes class names, or a type[BaseException] value (not int)
from types import TracebackType


class Manager:
    def __enter__(self) -> None:
        pass

    def __exit__(self, t: type[BaseException] | None, e: BaseException | None, tb: TracebackType | None) -> bool:
        n = 3
        return t is not None and issubclass(t, n)

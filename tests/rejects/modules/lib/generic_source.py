from typing import Protocol


class Source[T](Protocol):
    def next(self) -> T: ...


class Plain(Protocol):
    def next(self) -> int: ...


class Good:
    def next(self) -> int:
        return 1


def pull(s: Source[int]) -> int:
    return s.next()


def pull_plain(s: Plain) -> int:
    return s.next()

"""A union with a Protocol: str | PathLike, given an object that conforms, a subclass, or a str."""

from typing import Protocol


class PathLike(Protocol):
    def __fspath__(self) -> str: ...


class Here:
    def __init__(self, name: str) -> None:
        self.name = name

    def __fspath__(self) -> str:
        return "/" + self.name


class There(Here):
    def __fspath__(self) -> str:
        return super().__fspath__() + "/there"


def path_of(p: str | PathLike) -> str:
    if isinstance(p, str):
        return p
    return p.__fspath__()


def second(a: str, p: str | PathLike | None = None) -> str:
    return a if p is None else a + path_of(p)


def main() -> None:
    kept: list[str | PathLike] = ["s", Here("in"), There("list")]
    print(path_of("a"), path_of(Here("b")), path_of(There("c")), second("d"), second("e", Here("f")))
    for p in kept:
        print(path_of(p))
    like: PathLike = Here("direct")
    print(like.__fspath__(), path_of(like))


main()

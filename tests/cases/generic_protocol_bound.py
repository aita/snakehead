"""A type parameter's bound is a name the definition refers to: a private Protocol used only as
a bound is reached and declared, for a generic function and a generic class, and a value
conforms to it (the reachability walk did not see a bound, so an imported module's class
was an unknown type)."""

from types import TracebackType
from typing import Protocol


class _SupportsClose(Protocol):
    def close(self) -> None: ...


class _Resource:
    def __init__(self, name: str) -> None:
        self.name = name
        self.closed = False

    def close(self) -> None:
        self.closed = True


def keep[T: _SupportsClose](x: T) -> T:
    return x


class closing[T: _SupportsClose]:
    def __init__(self, thing: T) -> None:
        self.thing = thing

    def __enter__(self) -> T:
        return self.thing

    def __exit__(self, typ: type[BaseException] | None, value: BaseException | None,
                 traceback: TracebackType | None) -> None:
        self.thing.close()


def main() -> None:
    r = _Resource("a")
    with closing(r) as same:
        print(same.name, same is r)
    print(r.closed)
    k = keep(_Resource("b"))
    k.close()
    print(k.name, k.closed)


if __name__ == "__main__":
    main()

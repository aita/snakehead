"""An __exit__ that raises a KeyError on the way out of a with block: __exit__'s frame, then g's."""
from types import TracebackType


class Boom:
    def __enter__(self) -> None:
        pass

    def __exit__(self, t: type[BaseException] | None, e: BaseException | None,
                 tb: TracebackType | None) -> bool:
        d: dict[str, int] = {}
        return d["exit"] == 1


def g() -> None:
    with Boom():
        print("in")


def main() -> None:
    g()


if __name__ == "__main__":
    main()

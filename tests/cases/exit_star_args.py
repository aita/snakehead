"""An __exit__ that takes its arguments as one tuple, `*exc: object`: ignored, read by its places,
or passed on whole to the base class's."""

from typing import Any


class Quiet:
    def __init__(self, name: str) -> None:
        self.name = name

    def __enter__(self) -> "Quiet":
        print("enter", self.name)
        return self

    def __exit__(self, *exc: object) -> None:
        print("exit", self.name)


class Told(Quiet):
    def __exit__(self, *exc: object) -> None:
        exc_type_ = exc_value_ = "a local"  # (no name of the three arguments)
        print("told", exc_type_, exc_value_, exc[0] is None, repr(exc[1]), exc[2] is None)
        super().__exit__(*exc)


class Swallows:
    def __enter__(self) -> None:
        pass

    def __exit__(self, *args: Any) -> bool:
        return isinstance(args[1], ValueError)


class Outer:
    def __enter__(self) -> None:
        pass

    def done(self, e: BaseException | None) -> bool:
        print("done", repr(e))
        return e is None

    def __exit__(self, *exc: Any) -> None:
        print(self.done(exc[1]))


def main() -> None:
    with Quiet("a"):
        print("body")
    with Told("b"):
        pass
    try:
        with Told("c"):
            raise KeyError("k")
    except KeyError as e:
        print("left", e)
    with Swallows():
        raise ValueError("gone")
    try:
        with Swallows():
            raise OSError("stays")
    except OSError as e:
        print(e)
    try:
        with Outer():
            raise ValueError("v")
    except ValueError as e:
        print(repr(e))


main()

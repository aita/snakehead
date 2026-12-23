"""The main guard's function decorated: by a decorator that runs at the def, so that main is a
variable, called where the guard is."""

from collections.abc import Callable


def show(f: Callable[[], None]) -> Callable[[], None]:
    def wrapper() -> None:
        print("start")
        f()
        print("end")

    return wrapper


def first(f: Callable[[], None]) -> Callable[[], None]:
    print("first")
    return f


@first
def main() -> None:
    print("main")


@first
def other() -> None:
    print("other")


other()

if __name__ == "__main__":
    main()

"""An uncaught exception re-raised by a bare raise in a function its handler calls (C2):
reported at its first raise, with its args and its cause set by `from`."""


def rethrow() -> None:
    raise


def check(n: int) -> int:
    if n > 1:
        raise ValueError("too big", n) from KeyError(n)
    return n


def main() -> None:
    print(check(1))
    try:
        check(5)
    except ValueError as e:
        print("seen", repr(e), repr(e.__cause__))
        rethrow()


main()

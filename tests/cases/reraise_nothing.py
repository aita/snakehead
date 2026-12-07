"""A bare raise with nothing being handled (C2): RuntimeError at its line, uncaught."""


def rethrow() -> None:
    print("rethrowing")
    raise


def main() -> None:
    try:
        raise KeyError("done")
    except KeyError:
        pass
    rethrow()


main()

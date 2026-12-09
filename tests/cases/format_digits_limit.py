"""A format spec's width or precision above sys.maxsize: CPython's ValueError "Too many decimal
digits in format string" for a dynamic spec (the runtime saturated it and padded for ever),
and a precision of 19 digits up to sys.maxsize is only "precision too big"."""


def show(v: float, spec: str) -> None:
    try:
        print(f"{v:{spec}}")
    except ValueError as e:
        print("ValueError", e)


def main() -> None:
    show(1.5, "8.2f")
    show(1.5, "9999999999999999999")
    show(1.5, ".99999999999999999999f")
    show(1.5, "9223372036854775808")
    try:
        print(f"{2.5:.9000000000000000000f}")
    except ValueError as e:
        print("ValueError", e)


main()

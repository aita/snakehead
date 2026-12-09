"""A constant division by zero, negative shift or bad int() base raises when it runs, as
CPython's: the compiler accepts it, warns of it (always-raises) and try/except
catches it (SPEC.md 4.3)."""


def main() -> None:
    try:
        x = 1 // 0
        print("no", x)
    except ZeroDivisionError as e:
        print("div", str(e))
    try:
        x = 1 % 0
        print("no", x)
    except ZeroDivisionError as e:
        print("mod", str(e))
    try:
        x = 1 << -1
        print("no", x)
    except ValueError as e:
        print("shift", str(e))
    a = 3
    try:
        x = a >> -2
        print("no", x)
    except ValueError as e:
        print("rshift", str(e))
    try:
        print("no", int("10", 1))
    except ValueError as e:
        print("base", str(e))
    try:
        print("no", 1.5 / 0.0)
    except ZeroDivisionError as e:
        print("float", str(e))


main()

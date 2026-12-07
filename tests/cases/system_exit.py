"""sys.exit() and SystemExit (C6, SPEC.md 4.2): sys.exit(x) raises SystemExit(x), an ordinary
BaseException that finally clauses see and `except SystemExit` catches (not `except Exception`);
SystemExit.code is None, the int or the str; uncaught, it ends the program with CPython's status:
here 3, from the last line."""
import sys


class Done(SystemExit):
    pass


def leave(code: int | str | None) -> None:
    try:
        sys.exit(code)
    finally:
        print("finally runs")


def classify(n: int) -> str:
    if n < 0:
        sys.exit("negative")
    return "ok"


def main() -> None:
    codes: list[int | str | None] = [0, 7, "bye", None]
    for code in codes:
        try:
            leave(code)
        except SystemExit as e:
            print("caught", e.code, len(e.args), repr(e))
    try:
        sys.exit()
    except SystemExit as e:
        print(e.code is None, len(e.args))
    try:
        try:
            sys.exit(2)
        except Exception:
            print("not here")
    except BaseException as e:
        print(type(e).__name__)
    try:
        raise SystemExit(5)
    except SystemExit as e:
        print(e.code)
    try:
        raise Done("custom")
    except SystemExit as e:
        print(type(e).__name__, e.code, str(e))
    try:
        raise SystemExit
    except SystemExit as e:
        print(e.code)
    print(classify(1))
    try:
        classify(-1)
    except SystemExit as e:
        code = e.code
        if isinstance(code, str):
            print(code.upper())
    flag = True
    try:
        sys.exit(flag)
    except SystemExit as e:
        print(len(e.args))
    print("leaving")
    sys.exit(3)


if __name__ == "__main__":
    main()
    print("not reached")

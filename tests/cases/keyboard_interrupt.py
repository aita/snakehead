"""KeyboardInterrupt as an ordinary BaseException (SPEC.md 4.6): raised and caught by the program,
past `except Exception`, through a finally; uncaught at the end, the program ends as CPython's
does after Ctrl+C (killed by SIGINT; STATUS_CONTROL_C_EXIT on Windows)."""


class Stop(KeyboardInterrupt):
    pass


def work(n: int) -> int:
    total = 0
    for i in range(n):
        if i == 3:
            raise Stop("at", i)
        total += i
    return total


def guarded(n: int) -> str:
    try:
        return str(work(n))
    except Exception:
        return "caught by except Exception"
    finally:
        print("finally ran")


def main() -> None:
    try:
        print(guarded(10))
    except KeyboardInterrupt as e:
        print("interrupted:", type(e).__name__, len(e.args), str(e), isinstance(e, BaseException), isinstance(e, Exception))
    print(guarded(2))
    try:
        raise KeyboardInterrupt
    except BaseException as e:
        print(repr(e), str(e) == "")
    print(work(5))


main()

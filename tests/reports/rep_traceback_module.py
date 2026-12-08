"""The traceback module (SPEC.md 4.2) against CPython: __traceback__ (tb_lineno, tb_next) of an
error that jumped through three frames and of a raise through a recursion, extract_tb,
format_tb, format_exception (limit, chain, a cause), format_exc, print_exc, print_tb and
print_list. stdout shows the lines without paths or caret lines (8.1 item 4); print_exc,
print_exception, print_tb and print_list write to stderr, which the report normalizer compares."""
import traceback


class Bad(ValueError):
    def __str__(self) -> str:
        return "bad!"


def inner(xs: list[int], i: int) -> int:
    return xs[i]


def middle(xs: list[int], i: int) -> int:
    return inner(xs, i) + 1


def outer(i: int) -> int:
    return middle([1, 2, 3], i)


def raiser(n: int) -> None:
    if n == 0:
        raise Bad("x")
    raiser(n - 1)


def show(lines: list[str]) -> None:
    for s in lines:
        for ln in s.split("\n"):
            t = ln.strip()
            if t != "" and t.strip("~^") == "":
                continue
            if ln.startswith("  File "):
                ln = "  File" + ln[ln.index("\"", 8) + 1:]
            print(repr(ln))


def main() -> None:
    try:
        outer(5)
    except IndexError as e:
        tb = e.__traceback__
        while tb is not None:
            print(tb.tb_lineno)
            tb = tb.tb_next
        for fs in traceback.extract_tb(e.__traceback__):
            print(fs.name, fs.lineno, fs.line)
        show(traceback.format_tb(e.__traceback__))
        show(traceback.format_exception(e))
        show(traceback.format_exc().split("\n"))
        traceback.print_exc()
        traceback.print_tb(e.__traceback__)
        traceback.print_list(traceback.extract_tb(e.__traceback__))
    try:
        raiser(6)
    except Bad as e:
        show(traceback.format_exception(e, limit=2))
        show(traceback.format_exception(e, limit=-2))
        traceback.print_exception(e)
    try:
        try:
            outer(7)
        except IndexError as e:
            raise KeyError("k") from e
    except KeyError as k:
        show(traceback.format_exception(k))
        show(traceback.format_exception(k, chain=False))
    print(traceback.format_exc())


if __name__ == "__main__":
    main()

"""__traceback__ and the traceback module (SPEC.md 4.2, E3): the entries CPython adds (the
raising frame, each frame passed; a bare raise none, `raise e` one), tb_next and tb_lineno, an
operation's error that jumps through frames (its entries resolved at the first read), an
__exit__'s traceback, with_traceback() and assigning __traceback__, the module's text less
the file names (SPEC.md 8.1 item 4), and FrameSummary's line and equality."""
import traceback
from types import TracebackType


class Tagged(Exception):
    def __init__(self, n: int) -> None:
        super().__init__(n)
        self.n = n

    def __str__(self) -> str:
        return f"tagged {self.n}"


def lines(tb: TracebackType | None) -> list[int]:
    out: list[int] = []
    while tb is not None:
        out.append(tb.tb_lineno)
        tb = tb.tb_next
    return out


def lookup(d: dict[str, int], k: str) -> int:
    return d[k]


def through(d: dict[str, int], k: str) -> int:
    v = lookup(d, k)
    return v + 1


def reraise() -> None:
    try:
        through({}, "a")
    except KeyError:
        raise


def raise_again(e: KeyError) -> None:
    raise e


def no_paths(parts: list[str]) -> list[str]:
    out: list[str] = []
    for part in parts:
        for ln in part.split("\n"):
            if ln.strip() != "" and ln.strip().strip("~^") == "":
                continue   # a caret line (CPython's alone)
            if ln.startswith('  File "'):
                ln = "  File ..." + ln[ln.index('"', 8) + 1:]
            out.append(ln)
    return out


class Watch:
    def __enter__(self) -> "Watch":
        return self

    def __exit__(self, typ: type[BaseException] | None, value: BaseException | None,
                 tb: TracebackType | None) -> bool:
        print("exit", lines(tb))
        return True


def main() -> None:
    try:
        raise ValueError("here")
    except ValueError as e:
        print("same frame", lines(e.__traceback__))
    try:
        through({"b": 1}, "a")
    except KeyError as e:
        print("jumped", lines(e.__traceback__))
        tb = e.__traceback__
        frames = traceback.extract_tb(tb)
        print([f.name for f in frames], [f.lineno for f in frames], [f.line for f in frames])
        print(no_paths(traceback.format_tb(tb)))
        print(no_paths(traceback.format_tb(tb, limit=1)))
        print(no_paths(traceback.format_tb(tb, limit=-1)))
        print(repr(frames[-1]).replace(frames[-1].filename, "..."))
        last = frames[-1]
        print(last == traceback.FrameSummary(last.filename, last.lineno, "lookup", line="other"))
        print(last != traceback.FrameSummary(last.filename, last.lineno, "through"), last.line)
    try:
        reraise()
    except KeyError as e:
        print("bare raise", lines(e.__traceback__))
        try:
            raise_again(e)
        except KeyError as again:
            print("raise e", lines(again.__traceback__))
            print(no_paths(traceback.format_exception(again)))
    with Watch():
        through({}, "z")
    try:
        raise Tagged(7)
    except Tagged as t:
        t.add_note("first\nsecond")
        print(no_paths(traceback.format_exception(t)))
        print(t.with_traceback(None).__traceback__ is None)
        t.__traceback__ = None
        print(lines(t.__traceback__))
        print(no_paths(traceback.format_exception(t)))
    print(repr(traceback.format_exc()))
    print(traceback.format_exception(None))
    made = traceback.FrameSummary("f.py", 3, "g")
    print(repr(made.line), repr(traceback.FrameSummary("f.py", None, "g").line))
    print(repr(traceback.FrameSummary("f.py", 3, "g", line="  x = 1\n  y = 2").line))
    print(traceback.format_list([made, traceback.FrameSummary("g.py", 7, "h")]))
    print(traceback.format_list([]))
    print(traceback.format_exception_only(ValueError("plain")))
    print(traceback.format_exception_only(None))
    try:
        raise Tagged(9)
    except Tagged as tagged:
        tagged.add_note("one\n\ntwo")
        print(traceback.format_exception_only(tagged))


if __name__ == "__main__":
    main()

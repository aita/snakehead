"""The program's driver under CPython (tracebacks_run.cpp is the compiled one): each function
under an entry of its own, then the entries of what left it, in tracebacks.py, outermost first.
A generator's own frame is left out: its entries come with C3, the generator machines'
tests."""
import traceback
from collections.abc import Callable

from tracebacks import closing_loop, continuation_line, enter_raises, exit_raises, nested_with

GENERATORS = {"g"}


def show(name: str, f: Callable[[], object]) -> None:
    try:
        f()
        print(name, "returned")
    except Exception as e:
        print(name, type(e).__name__)
        for fs in traceback.extract_tb(e.__traceback__):
            if fs.filename.endswith("tracebacks.py") and fs.name not in GENERATORS:
                print(" ", fs.name, fs.lineno)


def main() -> None:
    show("closing_loop", closing_loop)
    show("exit_raises", exit_raises)
    show("enter_raises", enter_raises)
    show("nested_with", nested_with)
    show("continuation_line", continuation_line)


if __name__ == "__main__":
    main()

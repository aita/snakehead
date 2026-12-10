"""The program's driver under CPython (tracebacks_run.cpp is the compiled one): each function
under an entry of its own, then the entries of what left it, in tracebacks.py, outermost first.
A generator's own frame is among them (E3)."""
import traceback
from collections.abc import Callable

from tracebacks import closing_loop, continuation_line, enter_raises, exit_raises, nested_with, recursion


def show(name: str, f: Callable[[], object]) -> None:
    try:
        f()
        print(name, "returned")
    except Exception as e:
        print(name, type(e).__name__)
        entries = [(fs.name, fs.lineno) for fs in traceback.extract_tb(e.__traceback__)
                   if fs.filename.endswith("tracebacks.py")]
        if isinstance(e, RecursionError):   # the ends only: the depth differs
            print("  entries > 100:", len(entries) > 100)   # 200 deep on WebAssembly (SPEC.md 4.3)
            entries = entries[:2] + entries[-2:]
        for fname, line in entries:
            print(" ", fname, line)


def main() -> None:
    show("closing_loop", closing_loop)
    show("exit_raises", exit_raises)
    show("enter_raises", enter_raises)
    show("nested_with", nested_with)
    show("continuation_line", continuation_line)
    show("recursion", recursion)


if __name__ == "__main__":
    main()

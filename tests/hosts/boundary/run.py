"""The program's driver under CPython (boundary_run.cpp is the compiled one): each part under an
entry of its own, then the class of what left it and its traceback entries in boundary.py,
outermost first (the host's frames, gate.py's here, are not script frames)."""
import traceback
from collections.abc import Callable

from boundary import classes, halted, handed_on, overrides, refused_finally, uncaught


def show(name: str, f: Callable[[], object]) -> None:
    try:
        f()
        print(name, "returned")
    except BaseException as e:
        print(name, type(e).__name__, isinstance(e, Exception))
        for fs in traceback.extract_tb(e.__traceback__):
            if fs.filename.endswith("boundary.py"):
                print(" ", fs.name, fs.lineno)


def main() -> None:
    show("classes", classes)
    show("overrides", overrides)
    show("handed_on", handed_on)
    show("uncaught", uncaught)
    show("refused_finally", refused_finally)
    show("halted", halted)


if __name__ == "__main__":
    main()

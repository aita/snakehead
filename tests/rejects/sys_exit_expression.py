# error: 6:15: sys.exit() is supported as a statement only (it raises SystemExit)
import sys


def f(ok: bool) -> None:
    x = ok or sys.exit(1)
    print(x)

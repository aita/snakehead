# error: 6:14: sys.exit() takes an int, a str or None (typeshed's sys._ExitCode), not float
import sys


def f(code: float) -> None:
    sys.exit(code)

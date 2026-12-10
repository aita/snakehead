"""An unannotated conditional expression with None in one branch (`"b" if c else None`): a
str | None, as mypy infers it."""
import sys

c = len(sys.argv) > 5
x = "b" if c else None
y = None if c else 3
print(x, y)


def f(flag: bool) -> str:
    z = "q" if flag else None
    if z is None:
        return "none"
    return z * 2


print(f(True), f(False))

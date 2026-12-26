# print(*xs) in typed code: beside other values, with sep=, end= and file=.
import io
import sys


def shown(name: str, *values: float) -> None:
    print(name, *values, sep=": ")


xs = [1, 2, 3]
print(*xs)
print("a", *xs, 2.5, None, end="!\n")
print(*[x * x for x in xs], *("p", "q"), sep="-")
print(*"abc", *{"k": 1, "l": 2}, sep=",")
shown("v", 1.5, 2.0)
shown("none")
out = io.StringIO()
print(*xs, "end", file=out)
print(repr(out.getvalue()))
print("e", *xs, file=sys.stderr)
print(*xs, flush=True)

"""An uncaught SystemExit with no code (C6, SPEC.md 4.2): status 0, nothing on stderr."""
import sys


def check(xs: list[int]) -> int:
    if not xs:
        sys.exit()
    return xs[0]


print(check([4]))
print(check([]))
print("not reached")

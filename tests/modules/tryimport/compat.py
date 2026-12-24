"""Imports that may not be there: decided when the program is compiled."""

try:
    import fast as fast
    from fast import twice as twice
except ImportError:
    print("no fast")
    HAVE_FAST = False
else:
    HAVE_FAST = True

try:
    from pkg.slow import thrice as thrice
except ImportError:

    def thrice(n: int) -> int:
        return n * 3


try:
    import math as math

    LEVEL = 2
except (ModuleNotFoundError, AttributeError):
    LEVEL = 0
finally:
    print("level", LEVEL)

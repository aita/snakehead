# SPDX-License-Identifier: MIT
# An import that is not the module wanted: hasattr() of it decides, when compiling, whether the raise runs
try:
    import math as platform

    if not hasattr(platform, "tau"):
        raise ImportError("another module of that name")
except ImportError:
    import time as platform
print(round(platform.tau, 3))

try:
    import board

    if not hasattr(board, "name"):
        raise ImportError(f"another module of that {'name'}")
except ImportError:
    from hosts import desktop as board
print(board.name())

try:
    import board as other
    from hosts import desktop

    if hasattr(other, "speed") and not hasattr(desktop, "speed"):
        have = "speed"
    else:
        raise ModuleNotFoundError
    if hasattr(desktop, "nothing"):
        raise ImportError
except ModuleNotFoundError:
    have = "none"
else:
    print("else runs")
finally:
    print("finally runs")
print(have, other.speed, desktop.name())

try:
    import board as third

    if not hasattr(third, "draw"):
        raise ModuleNotFoundError("no draw")
except (ValueError, ImportError):
    third_there = False
else:
    third_there = True
print(third_there, third.speed)

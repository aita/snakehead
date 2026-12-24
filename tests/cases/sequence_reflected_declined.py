# SPDX-License-Identifier: MIT
# The TypeError where a str, a list or an int meets a __radd__ or a __rmul__ that declines: a
# sequence's own message, CPython's last to be asked.
class M:
    def __radd__(self, other: str) -> str:
        if other == "s":
            return NotImplemented
        return other + "m"


print("a" + M())
try:
    print("s" + M())
except TypeError as e:
    print(e)


class Tail:
    def __radd__(self, other: list[int]) -> int:
        if len(other) == 1:
            return NotImplemented
        return 5


print([1, 2] + Tail())
try:
    print([1] + Tail())
except TypeError as e:
    print(e)


class Num:
    def __radd__(self, other: int) -> int:
        if other == 1:
            return NotImplemented
        return 5

    def __rmul__(self, other: str) -> int:
        if other == "x":
            return NotImplemented
        return 6


try:
    print(1 + Num())
except TypeError as e:
    print(e)
try:
    print("x" * Num())
except TypeError as e:
    print(e)

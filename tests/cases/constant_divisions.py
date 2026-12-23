"""Constants made by a division, a floor division or a remainder: known when compiling, or made once."""

from typing import Final
from dataclasses import dataclass

Y: Final = 1 / 3
_Z: Final = -2 / 3
W: Final = 7 // 2 + 0.5
A: Final = Y * 2 + 1
B: Final = 10 / 4 / 2
C: Final = 1.5 / 3
D: Final = 9007199254740993 / 7
F: Final = 1e3 // 7
G: Final = 5.5 % 2
H: Final = 1 / 3 < 0.5
I: Final = 0.1 + 0.2


def f(a: float = Y, b: float = _Z, c: float = W) -> float:
    return a + b + c


@dataclass
class K:
    x: float = Y
    y: float = 1 / 8


print(f(), Y, _Z, W, A, B, C, D, F, G, H, I, K())

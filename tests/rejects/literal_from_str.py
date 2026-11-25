# error: 9:13: expected Literal['a', 'b'], got str
from typing import Literal

def f(m: Literal["a", "b"]) -> int:
    return 1

def main() -> None:
    s = "a"
    print(f(s))

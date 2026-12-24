# error: 6:14: a plain int where i32 is expected: write i32(x), which keeps x modulo the width
from snakehead.types import i32


def main() -> None:
    x: i32 = 5
    print(x)

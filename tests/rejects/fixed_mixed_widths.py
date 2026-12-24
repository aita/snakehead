# error: 6:11: u8 and u16 do not mix: convert one of them (u8(x) or u16(x))
from snakehead.types import u8, u16


def main() -> None:
    print(u8(1) + u16(2))

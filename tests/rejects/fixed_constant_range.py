# error: 6:11: 256 does not fit in u8
from snakehead import u8


def main() -> None:
    print(u8(256))

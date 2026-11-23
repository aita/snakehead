# error: 6:11: -1 does not fit in u64
from snakehead import u64


def main() -> None:
    print(u64(-1))

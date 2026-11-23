# error: 6:18: dict keys must be int, float, str, bool, an Enum or a tuple of them yet
from snakehead import i32


def main() -> None:
    counts: dict[i32, int] = {}
    print(counts)

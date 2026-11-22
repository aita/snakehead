# error: 6:18: dict keys must be int, str, bool or an Enum yet
from snakehead import i32


def main() -> None:
    counts: dict[i32, int] = {}
    print(counts)

# error: 7:11: expected dict[str, int], got dict[str, float]
from tables import total


def main() -> None:
    d: dict[str, float] = {"a": 1.0}
    total(d)

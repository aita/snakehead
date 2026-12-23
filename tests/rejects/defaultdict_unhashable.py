# error: 6:38: dict keys and set elements must be
from collections import defaultdict


def main() -> None:
    d: defaultdict[list[int], int] = defaultdict(int)
    d[[1]] = 2


main()

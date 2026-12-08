# expect: index out of range
"""heappop_max() of an empty heap: CPython's IndexError (CPython 3.14's max-heap functions),
reported at the line of Snakehead's heapq.py."""

from heapq import heappop_max


def main() -> None:
    heap: list[int] = []
    print(heappop_max(heap))


if __name__ == "__main__":
    main()

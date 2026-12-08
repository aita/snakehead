# expect: index out of range
"""heapreplace() and heapreplace_max() of an empty heap: CPython 3.14's IndexError and _heapq
message, reported at the line of Snakehead's heapq.py."""

from heapq import heapreplace, heapreplace_max


def main() -> None:
    heap: list[int] = []
    print(heapreplace(heap, 1))
    print(heapreplace_max(heap, 1))


if __name__ == "__main__":
    main()

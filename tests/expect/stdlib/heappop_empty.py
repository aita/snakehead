# expect: IndexError
"""heappop() of an empty heap: CPython's IndexError, reported at the line of snakehead's heapq.py
(CPython's heapq is C, so its traceback names the caller's line)."""

from heapq import heappop


def main() -> None:
    heap: list[int] = []
    print(heappop(heap))


if __name__ == "__main__":
    main()

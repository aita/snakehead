# expect: ValueError: batched(): incomplete batch
"""batched(..., strict=True) with a short last batch: CPython's ValueError at that batch."""

from itertools import batched


def main() -> None:
    for b in batched([1, 2, 3], 2, strict=True):
        print(b)


if __name__ == "__main__":
    main()

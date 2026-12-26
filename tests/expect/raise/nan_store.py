# expect: ValueError
# expect-not: store: after try
"""A nan key stored raises ValueError (Snakehead's own), which `except KeyError` does not catch
(review)."""
import sys


def store(d: dict[float, int], k: float) -> None:
    try:
        d[k] = 1
    except KeyError:
        print("KeyError")
    print("store: after try", file=sys.stderr)


def main() -> None:
    d: dict[float, int] = {1.0: 1}
    store(d, float("nan"))
    print("store: returned")


if __name__ == "__main__":
    main()

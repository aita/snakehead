"""snakehead.ffi: calls of functions without hints whose module imports generated modules that this
one does not (tests/ffi_test.py compares the output with CPython's)."""
from sums import minus, total


def main() -> None:
    print(total(4), minus(5))


if __name__ == "__main__":
    main()

"""A Ctrl+C while print() waits for a pipe nobody reads (tests/io_test.py)."""

import sys


def main() -> None:
    print("printing", file=sys.stderr)
    try:
        for i in range(10_000_000):
            print("line", i)
    except KeyboardInterrupt:
        print("interrupted", file=sys.stderr)
    print("the last line")


main()

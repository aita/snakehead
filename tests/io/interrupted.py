"""A Ctrl+C while a read waits (tests/io_test.py sends the signal once the first line came back)."""

import sys


def main() -> None:
    print(input(), flush=True)
    try:
        input()
    except KeyboardInterrupt:
        print("interrupted", flush=True)
    try:
        sys.stdin.readline()
    except KeyboardInterrupt:
        print("again")


main()

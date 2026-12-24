"""sys.stdout.reconfigure(line_buffering=...) for print() too (tests/io_test.py: a pipe, read while the program waits)."""

import sys


def main() -> None:
    print("kept")
    sys.stdout.reconfigure(line_buffering=True)
    print("a line")
    print("no end", end="")
    print(" but a return\r", end="")
    sys.stderr.write("lines\n")
    input()
    sys.stdout.reconfigure(line_buffering=False)
    print("kept again")
    sys.stderr.write("full\n")
    input()


main()

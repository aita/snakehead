"""print(), sys.stdout and its bytes, and what goes past them, in one order (tests/io_test.py: to a file and a pipe)."""

import os
import sys


def main() -> None:
    print("print", 1)
    sys.stdout.write("text 2\n")
    sys.stdout.flush()
    sys.stdout.buffer.write(b"bytes 3\n")
    sys.stdout.buffer.flush()
    print("print", 4, end=";")
    sys.stdout.write("text 5;")
    print("print", 6)
    print("flushed 7", flush=True)
    os.write(1, b"descriptor 8\n")
    print("print 9")
    sys.stdout.flush()
    os.write(1, b"descriptor 10\n")
    # more than any buffer holds, in lines and in one text
    for i in range(30_000):
        print("line", i)
    sys.stdout.write("x" * 300_000 + "\n")
    print("after it")
    sys.stdout.flush()
    os.write(1, b"descriptor 11\n")
    # what waits is written before what is not kept back
    print("waits 12")
    with open(1, "wb", closefd=False) as f:
        sys.stdout.flush()
        f.write(b"a file 13\n")
    print("the end", end="")


main()

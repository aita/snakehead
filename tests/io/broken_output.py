# SPDX-License-Identifier: MIT
"""A standard output that fails: what the program sees, and its end (tests/io_test.py)."""

import os
import sys


def main() -> None:
    r, w = os.pipe()
    os.close(r)
    try:
        os.write(w, b"x")
    except BrokenPipeError as e:
        print("caught", e, file=sys.stderr)
    if len(sys.argv) > 1:
        try:
            for i in range(10_000_000):
                print("line", i)
        except OSError as e:
            print("stopped", type(e).__name__, e, file=sys.stderr)
        return
    print("kept")
    try:
        sys.stdout.flush()
    except OSError as e:
        print("flush", type(e).__name__, e, file=sys.stderr)


main()

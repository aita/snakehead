"""A Ctrl+C while a write waits for a pipe nobody reads (tests/io_test.py sends one after each line)."""

import os


def main() -> None:
    r, w = os.pipe()
    f = open(w, "wb")
    print("a file", flush=True)
    try:
        for _ in range(100):
            f.write(bytes(10_000))
    except KeyboardInterrupt:
        print("interrupted", flush=True)
    os.close(r)
    try:
        f.close()
    except BrokenPipeError:
        print("not written")
    r, w = os.pipe()
    print("a descriptor", flush=True)
    try:
        os.write(w, bytes(1_000_000))
    except KeyboardInterrupt:
        print("interrupted")


main()

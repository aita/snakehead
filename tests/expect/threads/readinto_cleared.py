# expect: a ValueError or all of it
# SPDX-License-Identifier: MIT
"""readinto() of a bytearray that another thread clears meanwhile: a ValueError, and no byte past its end."""
import os
import sys
import tempfile
import threading
import time


def shrink(b: bytearray) -> None:
    while len(b) > 0:
        time.sleep(0)
        b.clear()


def main() -> None:
    fd, path = tempfile.mkstemp()
    with open(fd, "wb") as f:
        f.write(bytes(60_000))
    for _ in range(300):
        b = bytearray(60_000)
        t = threading.Thread(target=shrink, args=(b,))
        t.start()
        with open(path, "rb") as g:
            try:
                n = g.readinto(b)
                if n != 0 and n != 60_000:
                    sys.exit("another number of bytes")
            except (ValueError, BufferError):
                pass
        t.join()
    os.remove(path)
    sys.exit("a ValueError or all of it")


main()

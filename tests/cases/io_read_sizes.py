# SPDX-License-Identifier: MIT
"""Files of sizes about the buffer's read whole, in steps and while they grow."""
import io
import os
import tempfile

NAME = os.path.join(tempfile.mkdtemp(), "data")


def main() -> None:
    for size in (0, 1, 16383, 16384, 16385, 65536, 131072, 131073, 262144, 262145, 700001):
        data = bytes([i * 7 % 251 for i in range(1000)]) * (size // 1000 + 1)
        data = data[:size]
        with open(NAME, "wb") as f:
            f.write(data)
        with open(NAME, "rb") as g:
            assert g.read() == data and g.read() == b"" and g.read(5) == b""
        for step in (4096, 100000, 300000):
            with open(NAME, "rb") as g:
                parts = []
                while c := g.read(step):
                    parts.append(c)
                assert b"".join(parts) == data
        with open(NAME, "rb") as g:
            first = g.read(10)
            assert first + g.read() == data
            with open(NAME, "ab") as a:   # (it grows)
                a.write(b"more")
            assert g.read(100000) == b"more"
        with io.FileIO(NAME) as r:
            assert r.read(1 << 20) == data + b"more" and r.read(1 << 20) == b""
        print(size, "ok")
    os.remove(NAME)
    os.rmdir(os.path.dirname(NAME))


main()

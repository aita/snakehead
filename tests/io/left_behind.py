# SPDX-License-Identifier: MIT
"""Temporary files and directories that nothing closes: gone when the program has ended, by an
exception too (tests/io_test.py looks)."""

import os
import tempfile


def drop() -> None:
    for i in range(200):
        f = tempfile.NamedTemporaryFile("w")
        f.write(str(i))


def main() -> None:
    drop()
    f = tempfile.NamedTemporaryFile()
    f.write(b"never flushed")
    d = tempfile.TemporaryDirectory()
    os.makedirs(os.path.join(d.name, "a", "b"))
    with open(os.path.join(d.name, "a", "b", "c"), "w") as inside:
        inside.write("x")
    kept = tempfile.NamedTemporaryFile(prefix="kept", delete=False)
    kept.write(b"kept")
    print(os.path.exists(f.name), os.path.isdir(d.name))
    raise SystemExit(3)


main()

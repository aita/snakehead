# SPDX-License-Identifier: MIT
"""A path past Windows' 260 characters: made where the system's setting allows it (tests/io_test.py)."""

import os
import shutil


def main() -> None:
    root = os.path.abspath("long")
    path = root
    for _ in range(8):
        path = os.path.join(path, "d" * 50)
    try:
        os.makedirs(path, exist_ok=True)
        with open(os.path.join(path, "file.txt"), "w") as f:
            f.write("long")
        with open(os.path.join(path, "file.txt")) as back:
            print(back.read(), len(os.listdir(path)))
    except OSError as e:
        print("refused", e.errno)
    shutil.rmtree(root, ignore_errors=True)
    print(os.path.exists(root))


main()

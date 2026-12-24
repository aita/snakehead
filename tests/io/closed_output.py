# SPDX-License-Identifier: MIT
"""Printing when the program was started with an output closed (tests/io_test.py)."""


def main() -> None:
    with open("closed.txt", "w") as f:
        print("printed")
        f.write("the file's own")
        for i in range(10000):
            print(i)


main()

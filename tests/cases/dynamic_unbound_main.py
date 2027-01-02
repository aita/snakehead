# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Variables the main block binds, which functions read.
import sys


def main():
    print(opts, len(opts), table)
    for k in table:
        print(k, table[k])


class A:
    def who(self):
        return owner


if __name__ == "__main__":
    opts = ["a", 1]
    table = {"x": 1, "y": "z"}
    main()
    owner = 1
    print(A().who())
    owner = "me"
    print(A().who())

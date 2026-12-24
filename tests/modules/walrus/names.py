# SPDX-License-Identifier: MIT
base = (n := 3) + 1
if (flag := n > 2) and (deep := n * 2):
    print("lib", deep)
LIMIT: int = (top := 9)


def bump() -> int:
    global n
    return (n := n + 1)

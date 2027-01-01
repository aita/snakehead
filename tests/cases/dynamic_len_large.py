# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What a __len__ may give."""


class C:
    def __init__(self, n):
        self.n = n

    def __len__(self):
        return self.n

    def __index__(self):
        return 1


def f(n):
    try:
        return len(C(n))
    except Exception as e:
        return type(e).__name__, str(e)


for n in (3, 1 << 70, -1, -(1 << 70), True, 1 << 63, (1 << 63) - 1):
    print(f(n))

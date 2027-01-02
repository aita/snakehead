# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A value of a class, or None, or a value of another type: its text is made as an Any's, whose __str__ may raise."""


class V:
    def __init__(self, n):
        self.n = n

    def __str__(self):
        if self.n > 5:
            raise ValueError("big")
        return "V%d" % self.n



def pick(n):
    if n < 0:
        return None
    return V(n)



for i in (-1, 2, 9):
    x = pick(i)
    try:
        print(x)
        print(f"{x}!", str(x), "%s" % x)
    except ValueError as e:
        print("raised", e)

# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The text and == of values nested a hundred and more deep (WebAssembly holds 200), and of a list and a dict that hold themselves.
def nest(n):
    x = []
    i = 0
    while i < n:
        x = [x]
        i += 1
    return x


def show(n):
    a = nest(n)
    print(a == nest(n), a == nest(n + 1), len(repr(a)))
    loop = [1]
    loop.append(loop)
    d = {"loop": loop}
    d["me"] = d
    print(loop, d, [loop, loop])


show(150)

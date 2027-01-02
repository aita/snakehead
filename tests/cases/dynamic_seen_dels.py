# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""del of a local that is assigned again, or not read any more: it keeps its type; any other raises as in CPython."""
def f(n):
    x = n + 1
    del x
    x = n * 2
    return x


def last(n):
    big = [0] * n
    t = len(big)
    del big
    return t


def rounds(n):
    t = 0
    for i in range(n):
        part = [i] * 2
        t += sum(part)
        del part
    return t


def branch(n):
    y = n
    if n > 1:
        y = 5
        del y
        y = 6
    return y


def read_after(n):
    x = n
    del x
    try:
        return x
    except UnboundLocalError as e:
        return str(e)


def maybe(n):
    if n:
        x = 1
    try:
        del x
    except UnboundLocalError as e:
        return str(e)
    return "gone"


def again(n):
    out = []
    for i in range(n):
        if i:
            try:
                out.append(x)
            except UnboundLocalError as e:
                out.append(str(e))
        x = i
        del x
    return out


def twice(n):
    x = n
    del x
    try:
        del x
    except UnboundLocalError as e:
        return str(e)


print(f(3), last(4), rounds(3), branch(1), branch(2), read_after(1), maybe(0), maybe(1), again(3), twice(1))

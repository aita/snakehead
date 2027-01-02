# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A hint without a value makes the name the function's own, also where the hint counts as none (range is no type here)."""
y: range = range(2)


def declared():
    y: range
    return y


def on_one_path(n):
    y: range
    if n:
        y = range(n)
    return list(y)


def in_a_block(n):
    if n:
        y: range
    return y


for f in (declared, lambda: on_one_path(0), lambda: in_a_block(1)):
    try:
        print("no error", f())
    except UnboundLocalError as e:
        print(e)
print(on_one_path(3), y)

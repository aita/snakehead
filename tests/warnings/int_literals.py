# SPDX-License-Identifier: MIT
"""Int literals that are floats by what is asked of their names: each is warned of, but for one whose int nothing shows."""
xs = [0, 1]
xs.append(2.5)
d = {}
d["a"] = 0
d["b"] = 0.5
print(xs, d)


def spread(ys: list[float]) -> float:
    low = 0   # no warning: beside a float only
    total = 0
    for y in ys:
        if y < low:
            print(low - y)
        total += y
    return total


print(spread(xs), list[float]([3]))

# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An empty list, set or dict handed to a function that calls itself: its type is what the function puts into it.
def queens(n, row, cols):
    if row == n:
        return 1
    count = 0
    for c in range(n):
        if all(c != d and abs(c - d) != row - i for i, d in enumerate(cols)):
            count += queens(n, row + 1, cols + [c])
    return count
print(queens(6, 0, []))
def walk(n, seen):
    if n == 0:
        return len(seen)
    return walk(n - 1, seen | {n})
def fill(n, d):
    if n:
        d[n] = str(n)
        fill(n - 1, d)
    return d
def last(n, best):
    if n == 0:
        return best
    return last(n - 1, n if best is None else best)
print(walk(3, set()), fill(3, {}), last(4, None))
def mixed(n, out):
    if n:
        out.append(n if n % 2 else str(n))
        mixed(n - 1, out)
    return out
print(mixed(3, []), mixed(2, [None]))
def pairs(n, d):
    return d if n == 0 else pairs(n - 1, d | {n: n * n})
print(pairs(3, {}), pairs(1, {5: 5}))

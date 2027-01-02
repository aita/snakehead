# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A `break` or a `continue` in the `else` of an inner loop is the outer loop's, and leaves the inner one with its names as they are,
where the inner loop is written a second time with typed locals (docs/design/dynamic-speed.md, 5)."""


def next_round(i):
    out = []
    y = 2.5
    for _ in range(3):
        i += 1
        for _ in range(1):
            i += 1
            if i % 3 == 0:
                break
            out.append(repr(y))
        else:
            if i % 4 == 0:
                continue
            if (i + 0) % 2 == 0:
                y = [i]
        y = {"k": i}
    return out, i


def ends_it(i, k):
    total = 0
    while total < 1000:
        n = 0
        while n < 4:
            n += 1
            total += i * k + n
            i = (i * 3 + 1) % 17
            if total % 7 == 0:
                break
        else:
            total += 1
            if (total + i) % 5 == 0:
                break
            if i % 2 == 0:
                k += 1
                continue
        k += 2
    return total, i, k


def finds(limit):
    found = []
    last = 0
    for a in range(2, limit):
        for b in range(2, a):
            last = a * b - b * 2 + a % b
            if a % b == 0 and b * b <= a * 2:
                break
        else:
            found.append((a, last))
            last = -1
            continue
        last += 1
    return found, last


for start in range(5):
    print(next_round(start), ends_it(start, 2.5), ends_it(start, 1), finds(start * 4))
print(next_round(True), ends_it(2.0, 3))

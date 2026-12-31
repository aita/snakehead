# SPDX-License-Identifier: MIT
"""comb() of small numbers, whose products are taken in turn, and past them, by the factors of k!."""

import math

total = 0
for n in range(75):
    row = [math.comb(n, k) for k in range(n + 2)]
    assert row[0] == 1 and row[n] == 1 and row[n + 1] == 0
    if n > 0:
        before = [math.comb(n - 1, k) for k in range(n + 1)]
        for k in range(1, n + 1):
            assert row[k] == before[k - 1] + before[k]
    total += sum(row)
print(total, total == 2**75 - 1)
print(math.comb(60, 30), math.comb(61, 30), math.comb(200, 100), math.comb(28, 14))

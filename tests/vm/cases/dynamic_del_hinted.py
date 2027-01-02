# SPDX-License-Identifier: MIT
# snakehead: mode=python
def f(n):
    rows: list[int] = [n]
    print(rows)
    del rows


f(1)

# SPDX-License-Identifier: MIT
# snakehead: dynamic
def f(n):
    rows: list[int] = [n]
    print(rows)
    del rows


f(1)

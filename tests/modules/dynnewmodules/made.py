# SPDX-License-Identifier: MIT
# snakehead: mode=python
class M:
    def __new__(cls, *a):
        o = super().__new__(cls); o.made = a; return o
class Bodies:
    table = {}
    for i in range(2): table[i] = 1
    size = len(table)

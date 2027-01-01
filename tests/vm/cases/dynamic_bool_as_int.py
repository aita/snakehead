# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A bool where isinstance(v, int) was asked: an int in arithmetic, itself elsewhere."""
def kind(v):
    if v is None:
        return "None"
    if isinstance(v, int):
        return f"int {v * 2}"
    return f"float {v}"
for x in [1, True, False]:
    print(kind(x))
print(kind(2.5), kind(None))
def cmp(v):
    if isinstance(v, int): return v > 0, v == 1, v != 1, 1 <= v < 3, [10, 20][v], -v, v & 1, v | True, str(v), list(range(v))
    return v
print(cmp(True), cmp(2 - 1), cmp("x"))

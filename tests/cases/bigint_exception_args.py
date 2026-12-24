# SPDX-License-Identifier: MIT
# An int past 64 bits as an exception's argument, in str(e), repr(e) and a KeyError's text
def f(n: int) -> int:
    if n > 5:
        raise ValueError(n, 2**100)
    return n
try:
    f(2**70)
except ValueError as e:
    print(e)
    print(repr(e))
xs = [2**80, -2**90]
print(xs, (2**80, 1), {2**80: 1})
d = {2**80: 1}
try:
    d[2**81]
except KeyError as e:
    print(e)
print(f"{2**80} {2**80!r} {2**80:x} {-2**80:,}")

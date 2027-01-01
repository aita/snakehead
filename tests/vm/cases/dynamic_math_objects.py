# SPDX-License-Identifier: MIT
# snakehead: mode=python
# math's functions with a Decimal, a Fraction, objects with __float__ and __index__, and wrong ones
import math
from decimal import Decimal
from fractions import Fraction
class F:
    def __float__(self): return 2.0
class I:
    def __index__(self): return 9
def t(f, *a, **k):
    try: print(f(*a, **k))
    except Exception as e: print(type(e).__name__, e)
for x in Decimal("4"), Fraction(9, 4), F(), I(), True, "a", None, [], 1j, 10**400:
    t(math.sqrt, x); t(math.log, x); t(math.isnan, x); t(math.floor, x); t(math.hypot, x, 1); t(math.pow, x, 2); t(math.atan2, 1, x); t(math.isclose, x, 4, rel_tol=0.5); t(math.fsum, [x, 1]); t(math.ldexp, x, 2); t(math.trunc, x)
t(math.gcd, I(), 3); t(math.factorial, I()); t(math.comb, I(), 2); t(math.gcd, 1.5); t(math.factorial, 2.0); t(math.isqrt, I()); t(math.sqrt, -1); t(math.log, 0); t(math.log, 8, 2); t(math.log2, F()); t(math.dist, [1, F()], [0, 0])

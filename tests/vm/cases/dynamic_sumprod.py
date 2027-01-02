# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""math.sumprod of any numbers; functools.WRAPPER_ASSIGNMENTS."""
import math, random
from fractions import Fraction
from decimal import Decimal
print(math.sumprod([1,2,3],[4,5,6]), math.sumprod([], []), math.sumprod([0.1]*10,[1]*10), math.sumprod([1,2.5,True],[2,2,3]), math.sumprod([10**400],[2]))
print(math.sumprod([Fraction(1,3),2],[3,Fraction(1,2)]), math.sumprod([Decimal("1.5")],[2]), math.sumprod([1e308,1e308],[10,-10]), math.sumprod([float("inf")],[0.0]))
rnd = random.Random(5)
for k in range(5):
    xs=[rnd.uniform(-1e9,1e9) for _ in range(50)]; ys=[rnd.choice([rnd.uniform(-1,1)*10**rnd.randrange(-9,9), rnd.randrange(100)]) for _ in range(50)]
    print(math.sumprod(xs, ys), math.sumprod(xs+[1],ys+[2]))
try: math.sumprod([1],[1,2])
except ValueError as e: print(e)
import functools
print(functools.WRAPPER_ASSIGNMENTS, functools.WRAPPER_UPDATES)
def w(f):
    @functools.wraps(f, assigned=functools.WRAPPER_ASSIGNMENTS, updated=functools.WRAPPER_UPDATES)
    def g(): return f()
    return g
@w
def hello(): return 3
print(hello.__name__, hello())

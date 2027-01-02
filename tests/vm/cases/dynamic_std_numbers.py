# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Standard functions' numbers, of values that dynamic code has
import time, random, math, string, textwrap, statistics
def t(f, *a, **k):
    try: print(f(*a, **k))
    except Exception as e: print(type(e).__name__, e)
def g(x): return x
t(lambda: math.sqrt(g("a"))); t(lambda: math.gcd(g(4), g(6), g(True)))
random.seed(3); t(random.randint, 1, g(6)); t(lambda: random.uniform(g(1), 2)); t(lambda: math.sqrt(g(4)))
t(lambda: textwrap.wrap("aaa bbb ccc", g(4))); t(lambda: textwrap.fill("aaa bbb", width=g(4)))
t(math.gcd); t(math.lcm, 4, 6); t(math.hypot, 3, 4); t(math.fsum, (x for x in [1, 2.5]))
t(lambda: math.log(g(8), g(2))); t(lambda: math.floor(g(2.5))); t(statistics.mean, [1, 2, 3]); t(statistics.NormalDist(0, 1).cdf, 1)

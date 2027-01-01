# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What a complex number does not take: CPython's TypeErrors."""
def f(x): return x
def t(g):
    try: print(g())
    except TypeError as e: print(e)
t(lambda: f(1j)+f("a"))
t(lambda: f("a")+f(1j))
t(lambda: f("a")*f(1j))
t(lambda: f([1])*f(1j))
t(lambda: f(1j)-None)

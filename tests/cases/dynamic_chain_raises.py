# snakehead: mode=python
"""a < b < c of values of any types: what a comparison raises, the order, and each operand evaluated once."""
class V:
    def __init__(self, n): self.n = n
    def __le__(self, o): print("le", self.n); return self.n > 0
    def __ge__(self, o): print("ge", self.n); raise ValueError("ge")
def f(n):
    if not 5 <= n <= 7: raise OverflowError("x")
    return n
def h(n): return 1 < n < 5
def k(a, b, c): 
    r = a <= b <= c
    return r
def w(n):
    i = 0
    while 0 <= i < n: i += 1
    return i
def t(g, *a):
    try: print(g(*a))
    except Exception as e: print(type(e).__name__, e)
t(f, 5); t(f, "a"); t(f, None); t(f, V(3)); t(f, [1]); t(h, "a"); t(h, 3); t(k, V(1), V(2), 5); t(k, V(0), V(2), 5); t(w, 3); t(w, "a"); t(k, 1, 2, "a"); t(k, 3, 2, "a")
def z(x):
    print("z", x); return x
t(lambda a: z(a) < z(2) < z(3), 1); t(lambda a: z(a) < z(2) < z(3), 5); t(lambda a: a < z(2) < 3 < z(4), 1); t(lambda a: a == z("q") != z(4), "q")
t(lambda a: [a] < [2] < [3], 1); t(lambda a: a is None is not a, 1); t(lambda a: a < 5 == True, 2)
def y(a, b):
    while z(a) < b <= z(10): a += 1; b = b + 1 if b < 9 else 0
    return [i for i in range(9) if a < i <= b + 6], a if 0 < a < 100 else b
t(y, 7, 8); t(y, 7, "a")

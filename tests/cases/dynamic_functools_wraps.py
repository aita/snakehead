# snakehead: mode=python
# functools.wraps in dynamic code: a wrapper takes the name of what it wraps, and __wrapped__.
import functools
def log(f):
    @functools.wraps(f)
    def w(*a, **k): return f(*a, **k)
    return w
@log
def area(x): return x
def plain(x): return x
print(area.__name__, log(plain).__name__, area(1))
g = log(plain); print(g.__name__, repr(g)[:15], g.__qualname__)
class M:
    @log
    def go(self, x): return self, x
m = M(); print(m.go.__name__, M.go.__name__, m.go(1)[1])
def twice(f):
    @log
    @functools.wraps(f)
    def w(x):
        return f(f(x))
    return w
t = twice(lambda x: x + 1); print(t(1), t.__name__)
@log
def fact(n): return 1 if n < 2 else n * fact(n - 1)
print(fact(5), fact.__name__, fact.__wrapped__.__name__)


def late(x):
    return x


def bare(*a):
    return a


print(functools.update_wrapper(bare, late) is bare, bare.__name__, bare.__wrapped__ is late, bare(1))
print((lambda: bare)().__name__, functools.wraps(late)(lambda x: x).__name__)

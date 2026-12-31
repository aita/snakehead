# snakehead: dynamic
"""Code as Stackless programs have it: no hints, a stop in every sort of call."""
from collections.abc import Callable

from tasklets import channel, run, schedule, tasklet

class Base:
    def __init__(self, n):
        self.n = n
    def step(self, by=1):
        schedule()
        self.n += by
        return self.n

class Derived(Base):
    def step(self, by=1):
        return super().step(by=by) * 2

class Ctx:
    def __enter__(self):
        schedule(); return self
    def __exit__(self, a, b, c):
        schedule(); return False

class Made:
    def __init__(self):
        schedule(); self.v = 5

class Prop:
    @property
    def p(self):
        schedule(); return 6
    def __getitem__(self, i):
        schedule(); return i
    def __add__(self, o):
        schedule(); return 7
    def __len__(self):
        schedule(); return 3
    def __eq__(self, o):
        schedule(); return True
    def __hash__(self):
        return 1
    def __call__(self, x):
        schedule(); return x
    def __repr__(self):
        schedule(); return "P"
    def __iter__(self):
        schedule(); return iter([1])

def stop(x=0, *args, **kw):
    schedule(); return x

def g(n):
    for i in range(n):
        schedule()
        yield i

def deco(f):
    def w(*a, **k):
        return f(*a, **k)
    return w

@deco
def decorated(x, y=2):
    schedule(); return x + y

def c_call(): return stop(1)
def c_kw(): return stop(x=1)
def c_star(): return stop(*[1, 2], **{"k": 1})
def c_method(): return Base(1).step()
def c_super(): return Derived(1).step(2)
def c_bound():
    m = Base(1).step
    return m(3)
def c_table(): return {"a": stop}["a"](4)
def c_decorated(): return decorated(1, y=3)
def c_lambda(): return (lambda v: stop(v))(5)
def c_with():
    with Ctx():
        return stop(2)
def c_try():
    try:
        stop(); raise ValueError("e")
    except ValueError:
        stop(); return "caught"
    finally:
        stop()
def c_for(): return [x for x in g(2)]
def c_list(): return list(g(2))
def c_sum(): return sum(g(3))
def c_next(): return next(g(2))
def c_yieldfrom():
    def h():
        yield from g(2)
    return [x for x in h()]
def c_genexp(): return [y for y in (stop(x) for x in [1, 2])]
def c_init(): return Made().v
def c_property(): return Prop().p
def c_getitem(): return Prop()[4]
def c_add(): return Prop() + 1
def c_len(): return len(Prop())
def c_eq(): return Prop() == 3
def c_in(): return Prop() in [Prop()]
def c_dictkey(): return {Prop(): 1}[Prop()]
def c_callable(): return Prop()(8)
def c_repr(): return repr(Prop())
def c_iter(): return [x for x in Prop()]
def c_sort(): return sorted([2, 1], key=lambda x: stop(x))
def c_map(): return list(map(stop, [1, 2]))
def c_getattr(): return getattr(Base(1), "step")()
def c_max(): return max([1, 2], key=stop)

cases = [c_call, c_kw, c_star, c_method, c_super, c_bound, c_table, c_decorated, c_lambda, c_with, c_try, c_for, c_list, c_sum, c_next, c_yieldfrom,
         c_genexp, c_init, c_property, c_getitem, c_add, c_len, c_eq, c_in, c_dictkey, c_callable, c_repr, c_iter, c_sort, c_map, c_getattr, c_max]
turns = [0]
busy = [True]
def other():
    while busy[0]:
        turns[0] += 1
        schedule()

for c in cases:
    busy[0] = True
    def f(c=c):
        before = turns[0]
        try:
            r = c()
            print(c.__name__, r, "stopped" if turns[0] > before else "DID NOT STOP")
        except RuntimeError as e:
            print(c.__name__, "REFUSED", e)
        busy[0] = False
    tasklet(f)()
    tasklet(other)()
    run()

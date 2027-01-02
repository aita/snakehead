# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A def in a loop whose parameters have defaults that the loop computes: each function made has the values of its own turn."""
import functools

fs = []
for i in range(3):
    def get(i=i):
        return i
    fs.append(get)
print([f() for f in fs], fs[0](5), fs[1](i=7), get(), get.__name__, get.__qualname__)

shown = {}
for name, size in [("a", 1), ("b", 2)]:
    def show(x, *rest, name=name, size=size * 10, plain=3):
        """What is shown."""
        return name, size, plain, x, rest
    shown[name] = show
print(shown["a"](1), shown["b"](2, 3, size=0), shown["a"](0, plain=4), show.__doc__)


def outer(n):
    made = []
    k = 0
    while k < n:
        def one(a, b: int = k, c=[]):
            c.append(a)
            return a + b, list(c)
        made.append(one)
        k += 1
    return made, one


made, last = outer(3)
print(made[0](1), made[0](2), made[2](1), last(5, 6), last is made[2], one_name := last.__qualname__)


def counters():
    total = 0
    out = []
    for step in (1, 10):
        def bump(step=step):
            nonlocal total
            total += step
            return total
        out.append(bump)
    return out


b1, b10 = counters()
print(b1(), b10(), b1(), b1(5))


def twice(f):
    @functools.wraps(f)
    def call(*args, **kwargs):
        return f(*args, **kwargs), f(*args, **kwargs)
    return call


both = []
for word in ("x", "y"):
    @twice
    def say(mark="!", word=word):
        return word + mark
    both.append(say)
print([f() for f in both], both[0]("?"), say.__name__)

order = []


def told(x):
    order.append(x)
    return x


for t in range(2):
    def many(a=told(("a", t)), *, c=told(("c", t)), b=told(("b", t))):
        return a, b, c
print(order, many(), many(1, b=2))

for k in range(2):
    if k:
        def chosen(k=k):
            return "odd", k
    else:
        def chosen(k=k):
            return "even", k
    print(chosen(), chosen(9))

for v in range(2):
    def nested(v=v):
        def inner(w=v + 1):
            return v, w
        return inner
    print(nested()(), nested(5)(), nested(5)(6))
try:
    get(1, 2)
except TypeError as e:
    print(e)
try:
    show()
except TypeError as e:
    print(e)
for q in range(2):
    def fails(q=q):
        raise ValueError(q)
try:
    fails()
except ValueError as e:
    print("ValueError", e)

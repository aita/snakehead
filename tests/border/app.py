# snakehead: mode=python
import app_lists
class Account:
    def __init__(self, name):
        self.name = name
        self.total = 1
        self.items = [1, "two"]
    def add(self, n):
        self.items.append(n)
        self.total += n
    def __repr__(self):
        return f"Account({self.name!r}, {self.total})"
def missing_key():
    return {}["k"]
def rec2(f, n):
    return 0 if n == 0 else 1 + f(rec2, n - 1)
def twice(x):
    return x * 2
def area_of(o):
    return o.area(3)
def run(exports):
    add, fill, same, sq, use, walk, fail, catch, call_back, cycle, keep, rec, compare, Shape, churn, more = exports()
    print(add(1), add(1, 2), add("a", b="b"), add(a=1.5, b=2), add(10**30))
    try:
        add()
    except TypeError as e:
        print("TypeError", e)
    try:
        add(1, 2, c=3)
    except TypeError as e:
        print("TypeError", e)
    xs = [0]
    ys = fill(xs)
    print(xs, ys is xs, same(xs, ys), same(xs, [1]), same([1], [1]))
    ys.append("here")
    ys[3].append(4)
    print(xs, len(ys), walk(xs))
    print(sq, sq.name, sq.sides, sq.title, sq.area(2), sq.area(2, 3, 4, 5, unit="m"), sq.area(k=1))
    sq.title = "ROUND"
    sq.sides = 0
    sq.tags.append("t")
    print(sq.name, sq.title, sq.sides, sq.tags, sq == sq, sq == 1, hash(sq) == hash("round"))
    try:
        sq.nothing
    except AttributeError as e:
        print("AttributeError", e)
    own = Shape("own")
    for turn in range(3):   # (an attribute that the module's object gets hides a method where the class's was called)
        print(area_of(own), area_of(sq))
        if turn == 1:
            own.area = twice
    a = Account("Ann")
    print(use(a), a.total, a.items)
    try:
        fail(3)
    except ValueError as e:
        print("ValueError", e)
    print(catch(missing_key))
    print(call_back(twice, [1, "a", 2.5]), call_back(add, [1, 2]))
    c = cycle()
    print(c, c[2] is c, c[2][2][0])
    k = keep(a)
    print(k[0] is a, keep(sq) is k, k[1] is sq, k)
    print(rec(rec2, 50))
    print(compare([1, "a", 2.5]))
    print(same(sq, sq), same(a, a), same(add, add), add is add)
    try:
        rec(rec2, 100000)
    except RecursionError as e:
        print("RecursionError", e)
    print(rec(rec2, 60))
    # (objects of both sides, enough of them for collections in between)
    held = churn(Account, 40000)
    shapes = []
    for i in range(20000):
        s = keep(i)
        o = s.pop()
        if i % 100 == 0:
            shapes.append((o, [str(o)]))
    print(len(held), held[-1], held[-1].items, sum([len(h.items) for h in held]), len(shapes), shapes[-1], fill(shapes)[0])
    containers(more)


def value_of(d, k):
    return d[k]


def grow(xs, i):
    if i < 3:
        xs.append(str(i))
    return len(xs)


def is_in(s, k):
    return (k, k in s, len(s))


def words():
    yield "a"
    yield "b"


def double(x):
    return x * 2


def containers(more):
    walk_own, append_while, lists, Limits, Point, Frozen, Pair, make_dict, make_set, walk_dict, walk_set, change, look, numbers, total, kwargs, closing, frozen, bad_eq, of_lists = more()
    print(walk_own(grow))
    mine = [10]
    print([(x, append_while(mine, 6)) for x in mine], mine)
    made = lists()
    print(made)
    for x in made[:4]:
        x.append("end")
    print(made[:4])
    d = make_dict(6)
    print(d, d[(1, "t")]["in"] is d, list(d), len(d), type(d) is dict, 3 in d, 3.0 in d, d[4])
    s = make_set(12)
    print(s, len(s), "x" in s, type(s) is set, [x for x in s])
    print(change(d, s), d, s)
    print(walk_dict(make_dict(9), value_of))
    print(walk_set(make_set(9), is_in))
    mine = {"a": 1, 2: "b", (3, "c"): None, 4.0: 4}
    print(look(mine, ["a", 2, (3, "c"), 4, "z", 2.0]), change({0: 1, "s": 2}, {"x", "y"}))
    print(walk_dict(mine, value_of), walk_set({1, 2, 3}, is_in))
    k = kwargs(a=1, b=[2])
    k["c"] = 3
    print(k, kwargs(**k), kwargs(**k) == k)
    g = numbers(3)
    print(next(g), g.send("sent"), next(g), list(g), g is g, type(g).__name__)
    print(total([1, 2, 3]), total(x * x for x in range(4)), total(range(5)), [x for x in numbers(2)])
    try:
        g = numbers(0)
        next(g)
        next(g)
    except StopIteration as e:
        print("StopIteration", e.value)
    c = closing(double)
    print(c(1), c(5), c is c)
    f = frozen()
    print(f == frozenset([1, (2, "x")]), hash(f) == hash(frozenset([1, (2, "x")])), (2, "x") in f, {f: 1}[frozen()])
    o = Limits()
    print(o.top, o.low)
    o.later = [1]
    o.top = 8
    print(o.later, o.top, hasattr(o, "nothing"), getattr(o, "later"))
    p, q = Point(1), Point(1, 3)
    print(p, p == Point(1, 2), p < q, p == q, sorted([q, p]), isinstance(p, Point), isinstance(p, Limits), type(p) is Point)
    z = Frozen("k")
    print(z, {z: 1}[Frozen("k")], hash(z) == hash(Frozen("k")))
    t = Pair(5)
    left, right = t
    print(t, left, right, t[0], len(t), t == (5, "r"), t.right, 5 in t)
    try:
        Point()
    except TypeError as e:
        print("TypeError", e)
    # a list of the module's that goes to the program while a dict of the module's is searched (border_test.py: WALKED)
    try:
        print("walked", bad_eq(double, [1]), bad_eq(double, d))
    except TypeError as e:
        print("walked", e)
    app_lists.run(of_lists)

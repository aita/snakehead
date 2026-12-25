# snakehead: dynamic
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
def run(exports):
    add, fill, same, sq, use, walk, fail, catch, call_back, cycle, keep, rec, compare, Shape, churn = exports()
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
    # (objects of both sides, enough of them for collections in between)
    held = churn(Account, 40000)
    shapes = []
    for i in range(20000):
        s = keep(i)
        o = s.pop()
        if i % 100 == 0:
            shapes.append((o, [str(o)]))
    print(len(held), held[-1], held[-1].items, sum([len(h.items) for h in held]), len(shapes), shapes[-1], fill(shapes)[0])

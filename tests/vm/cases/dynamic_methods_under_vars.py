# snakehead: mode=python
# what is stored through vars(o) or o.__dict__ hides a method of o's class
import json


class O:
    def __init__(self, t=0):
        self.t = t

    def m(self):
        return "orig"

    def k(self):
        return self.m()

    def add(self, a, b=3):
        return a + b

    def both(self, a):
        return self.add(a), self.add(a, b=1)

    def turn(self):
        r = []
        for i in range(4):
            if i == 2:
                vars(self)["m"] = f
            r.append(self.m())
        return r

    def fill(self, **kw):
        self.__dict__.update(kw)
        return self.m()

    def fill_each(self, kw):
        for name, v in kw.items():
            self.__dict__[name] = v
        return self.m()


class P(O):
    def m(self):
        return "P" + super().m()


def f():
    return "new"


def num():
    return 7


def times(a, b=10):
    return a * b


def call(o: O):
    return o.m()


def size(o: O) -> int:
    return o.add(4)


def put(d, name, v):
    d[name] = v


def hot(o):
    s = 0
    for _ in range(3000):
        s += len(o.m())
    return s


def see(o):
    print(call(o), o.k(), o.m(), getattr(o, "m")())


for cls in [O, P]:
    o = cls()
    see(o)
    vars(o)["m"] = f
    see(o)
    see(cls())

    o = cls()
    o.__dict__["m"] = num
    see(o)

    o = cls()
    vars(o).update(m=f)
    see(o)

    o = cls()
    vars(o).update({"m": num})
    see(o)

    o = cls()
    vars(o).update([("m", f)])
    see(o)

    o = cls()
    d = vars(o)
    d["m"] = f
    see(o)
    d["m"] = num
    see(o)

    o = cls()
    print(vars(o).setdefault("m", f)())
    see(o)

    o = cls()
    vars(o).__setitem__("m", f)
    see(o)

    o = cls()
    for name in ["m", "k"]:
        vars(o)[name] = f
    see(o)

    o = cls()
    put(o.__dict__, "m", f)
    see(o)

    o = cls()
    put(getattr(o, "__dict__"), "m", num)
    see(o)

    o = cls()
    print(o.turn(), o.fill(m=num), cls().fill(t=3), cls().fill_each({"t": 1, "m": f}))

    o = cls()
    print(size(o), o.both(2), hot(o))
    vars(o)["add"] = times
    vars(o)["m"] = lambda: "four"
    print(size(o), o.both(2), hot(o))

    b = o.add
    vars(o)["add"] = lambda a, b=0: (a, b)
    print(b(2), o.add(2))

objs = [O(1), P(2)]
for o in objs:
    vars(o)["m"] = f
print([o.m() for o in objs], [o.m() for o in [O(), P()]])


# only reads of the dict: the methods stay as they are
class Q:
    def __init__(self):
        self.a = 1

    def m(self):
        return 5

    def go(self):
        return self.m() + self.a


q = Q()
print(
    {**vars(q)},
    [n for n in vars(q)],
    vars(q)["a"],
    "a" in q.__dict__,
    len(vars(q)),
    sorted(vars(q)),
    dict(vars(q)),
    vars(q) == {"a": 1},
)
for k, v in vars(q).items():
    print(k, v, q.go())
print(json.dumps(vars(q)), q.go())

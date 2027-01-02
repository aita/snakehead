# snakehead: mode=python
# setattr() whose object or name is a call: each is asked once, in CPython's order, and the store is of that object
class Plain:
    pass


class Kind:
    x = 1


class Looks:
    def __get__(self, obj, owner):
        return "got"


def told(what, value):
    print(what)
    return value


def through(table, v):
    setattr(table["kind"], "x", v)


p = Plain()
setattr(told("object", p), told("name", "a"), told("value", 1))
setattr(told("object", p), "b", told("value", 2))
setattr(p, "C".lower(), told("value", 3))
print(p.a, p.b, p.c)

setattr(told("class", Kind), told("name", "x"), told("value", 5))
print(Kind.x, Kind().x)
through({"kind": Kind}, 6)
print(Kind.x, Kind().x)

# (an object's own descriptor is a value as any other)
setattr(told("object", p), "looks", Looks())
print(type(p.looks).__name__)

ps = [Plain(), Plain()]
for i in range(2):
    setattr(ps[i], "n" + str(i), i * 10)
[setattr(ps[i], "k" + str(i), told("value", i)) for i in range(2)]
put = lambda os, v: setattr(os[0], "m", v)
put(ps, 7)
print(ps[0].n0, ps[1].n1, ps[0].k0, ps[1].k1, ps[0].m, hasattr(ps[1], "m"))

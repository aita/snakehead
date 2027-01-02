# snakehead: mode=python
# object.__delattr__(o, "x") and o.__delattr__("x") take away what __init__ set, as del o.x does
class Told:
    def __init__(self):
        self.x = 1
        self.y = 2
        self.z = 3

    def __delattr__(self, name):
        print("del", name)
        object.__delattr__(self, name)


class Plain:
    def __init__(self):
        self.a = 1
        self.b = 2


def tries(what):
    try:
        what()
    except AttributeError as e:
        print(e)


t = Told()
del t.x
print(hasattr(t, "x"), t.y)
object.__delattr__(t, "y")
print(hasattr(t, "y"))
tries(lambda: object.__delattr__(t, "y"))
t.__delattr__("z")
tries(lambda: delattr(t, "z"))
t.z = 4
print(t.z, vars(t))

p = Plain()
object.__delattr__(p, "a")
tries(lambda: p.a)
p.__delattr__("b")
tries(lambda: p.b)
tries(lambda: p.__delattr__("b"))
p.a = 5
print(vars(p), Plain().a)

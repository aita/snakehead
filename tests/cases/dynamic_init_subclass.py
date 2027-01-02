# snakehead: mode=python
# __init_subclass__: called with each class below, once its body has run, with the keywords of its class statement.
registry = {}
class Runner:
    def __init_subclass__(cls, **kwargs):
        super().__init_subclass__(**kwargs)
        registry[cls.__name__] = cls
    def run(self): return type(self).__name__
class RA(Runner): pass
class RB(Runner):
    def run(self): return "b!"
class RC(RB): pass
print(sorted(registry)); print([registry[n]().run() for n in sorted(registry)])


class Shape:
    kinds = {}
    def __init_subclass__(cls):
        cls.kinds[cls.kind] = cls
class Sq(Shape):
    kind = "sq"
    def __init__(self, s): self.s = s
    def area(self): return self.s ** 2
class Ci(Shape):
    kind = "ci"
    def __init__(self, r): self.r = r
    def area(self): return 3 * self.r
def make(k, *a): return Shape.kinds[k](*a)
print(make("sq", 3).area(), make("ci", 2).area(), sorted(Shape.kinds))



class Tagged:
    tags = []

    def __init_subclass__(cls, tag=None, **kw):
        super().__init_subclass__(**kw)
        Tagged.tags.append((cls.__name__, tag))


class T1(Tagged, tag="one"):
    x = 1


class T2(Tagged):
    def __init_subclass__(cls, /, **kw):
        super().__init_subclass__(**kw)
        print("below T2", cls.__name__, sorted(kw))


class T3(T2, tag="three"):
    """Two hooks."""


print(Tagged.tags)

# snakehead: mode=python
# Static and class methods called on a class that is a value: out of a dict, as a parameter, a result of another.
class Shape:
    kinds = {}
    made = 0

    def __init__(self, size):
        self.size = size

    @classmethod
    def register(cls, kind):
        cls.kinds[kind] = cls
        return cls

    @classmethod
    def create(cls, *sizes, scale=1):
        return [cls(s * scale) for s in sizes]

    @staticmethod
    def check(size):
        return size > 0

    def area(self):
        return self.size


class Square(Shape):
    def area(self):
        return self.size ** 2


class Cube(Square):
    @classmethod
    def create(cls, *sizes, scale=1):
        made = super().create(*sizes, scale=scale)
        print("cubes", cls.__name__, len(made))
        return made

    def area(self):
        return self.size ** 3


for kind, shape in [("shape", Shape), ("square", Square), ("cube", Cube)]:
    print(shape.register(kind).__name__, shape.check(1), shape.check(size=-1))
for kind in sorted(Shape.kinds):
    print(kind, [type(s).__name__ + str(s.area()) for s in Shape.kinds[kind].create(1, 2, scale=3)])


def first(k):
    make = k.create
    return make(5)[0].area()


print(first(Square), first(Cube), [f(3) for f in (Shape.check, Cube.check)])
try:
    Shape.kinds["cube"].check()
except TypeError as e:
    print(e)

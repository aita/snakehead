# snakehead: mode=python
# A Protocol of another module, dynamic or typed, as a hint of dynamic code.
import areas
from areas import HasArea
from named import Named


class Sq:
    def __init__(self, a):
        self.a = a

    def area(self):
        return self.a**2

    def name(self):
        return "sq"


class Ex(HasArea):
    def area(self):
        return 0


def f(x: HasArea, y: areas.HasArea, z: Named):
    return x.area(), y.area(), z.name()


print(f(Sq(2), Ex(), Sq(1)))

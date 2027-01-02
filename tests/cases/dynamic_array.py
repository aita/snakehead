# snakehead: mode=python
"""Values of dynamic code given to array.array(), and arrays kept where the type is known only as the program runs."""
import array


def canvas(width, height, fill):
    return array.array("B", [fill] * (width * height))


class Shape:
    def __init__(self, sides):
        self.sides = sides
        self.lengths = array.array("d", sides)

    def grow(self, more):
        self.lengths.extend(more)
        return sum(self.lengths)


a = canvas(3, 2, 7)
a[1] = 255
print(a.tolist(), len(a), a.typecode)
s = Shape([1, 2.5, 3])
print(s.grow((4, 5)), s.grow([0.5]), s.lengths)
for wrong in ["abc", None, 5]:
    try:
        print(Shape(wrong).lengths)
    except TypeError:
        print("TypeError")
try:
    canvas(1, 1, 300)
except OverflowError as e:
    print(e)


class Grid:
    def __init__(self, w, h, data=None):
        self.w = w
        self.data = array.array("d", [0]) * (w * h)
        if data is not None:
            self.fill(data)

    def fill(self, data):
        for i in range(len(self.data)):
            self.data[i] = data[i]

    def copy_from(self, other):
        self.data[:] = other.data[:]


g, h = Grid(2, 2, [1, 2.5, 3, 4]), Grid(2, 2)
h.copy_from(g)
h.data[0] += 7
print(g.data, h.data, g.data == h.data, g.data < h.data)
for bad in ["x", None]:
    try:
        g.data[1] = bad
    except TypeError as e:
        print(e)
kept = {"a": g.data, "b": array.array("i", range(3)), "c": [1]}
for name, v in kept.items():
    v.append(9)
    print(name, v, len(v), v[-1], sum(v))
print(g.data, isinstance(kept["b"], list), type(kept["b"]).__name__)

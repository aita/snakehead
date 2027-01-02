# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code (docs/design/microcontroller.md, 9.8): objects, dunder methods, inheritance,
# generators, and the boundary with annotated (typed) functions in the same module.


class Vec:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __add__(self, other):
        return Vec(self.x + other.x, self.y + other.y)

    def __eq__(self, other):
        return self.x == other.x and self.y == other.y

    def __len__(self):
        return 2

    def __repr__(self):
        return "Vec(" + repr(self.x) + ", " + repr(self.y) + ")"


class Animal:
    def __init__(self, name):
        self.name = name

    def speak(self):
        return self.name + " makes a sound"

    def greet(self, other):
        return "hello " + other.name


class Dog(Animal):
    def speak(self):
        return self.name + " barks"


def area(w: float, h: float) -> float:
    return w * h


def shout(s: str) -> str:
    return s.upper() + "!"


def count_up(n):
    i = 0
    while i < n:
        yield i
        i = i + 1


def apply(f, v):
    return f(v)


def double(v):
    return v * 2


def main():
    a = Vec(1, 2)
    b = Vec(3, 4)
    c = a + b
    print(c, len(c), c == Vec(4, 6), c != a)
    pets = [Animal("cat"), Dog("rex")]
    for p in pets:
        print(p.speak())
    print(pets[0].greet(pets[1]))
    m = pets[1].speak
    print(m())
    w = 3
    print(area(w, 2.5), shout("hey"))
    g = count_up(3)
    print(next(g), next(g), next(g), next(g, "done"))
    total = 0
    for v in count_up(5):
        total = total + v
    print(total)
    print(apply(double, 21), apply(double, "ab"))
    nums = [5, 3, 8, 1]
    nums.sort()
    print(nums, nums.index(8), nums.count(3))
    info = {"name": "x", "n": 2}
    for k in info:
        print(k, info[k])
    for v in info.values():
        print(v)
    print(len(info.keys()), info.get("missing", 0))
    s = 0.0
    for i in range(4):
        s = s + i / 2
    print(s, f"{s:.2f}", f"{w:>4}|{w:<4}|")
    x = None
    try:
        x.foo()
    except AttributeError as e:
        print("AttributeError:", e)
    try:
        print(w < "a")
    except TypeError as e:
        print("TypeError:", e)


if __name__ == "__main__":
    main()


# an object with no __repr__: object's own
class Bare:
    pass


def bare(x):
    print(repr(x).split(" at ")[0], str([x]).split(" at ")[0], f"{x}".split(" at ")[0], ("%r" % (x,)).split(" at ")[0])


bare(Bare())

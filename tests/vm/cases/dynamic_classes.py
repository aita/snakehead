# SPDX-License-Identifier: MIT
# snakehead: mode=python
# More of dynamic code as CPython runs it: `and`/`or` giving an operand, class attributes (read
# through the object's class, a subclass's own first, and assigned as C.x), round, divmod, pow,
# hex, chr, ord, getattr, hasattr, setattr, isinstance with tuple and type(x).__name__.
def noisy(v):
    print("eval", v)
    return v

def main_andor():
    acc = [1]
    x = None
    print(acc and acc[0], x or "default", 0 or [] or "z", 1 and 2 and 3, None and noisy(1), noisy(0) or noisy(5))
    name = x or ""
    items = x or []
    print(repr(name), items, (3 > 2) and "yes", not acc)
    if acc and x is None:
        print("cond ok")


class Animal:
    sound = "..."
    def __init__(self, name):
        self.name = name
    def speak(self):
        return self.name + " says " + self.sound
    def __repr__(self):
        return "Animal(" + repr(self.name) + ")"

class Dog(Animal):
    sound = "woof"

def main_c_class():
    pets = [Animal("x"), Dog("rex")]
    for p in pets:
        print(p.speak())
    print(pets, Dog.sound, pets[1].sound)


class Counter:
    count = 0
    names = []

    def __init__(self, name):
        self.name = name
        Counter.count += 1
        Counter.names.append(name)

    def describe(self):
        return self.name + " of " + str(self.count)

class Special(Counter):
    kind = "special"

def main_c_class2():
    a = Counter("a")
    b = Special("b")
    print(Counter.count, Counter.names, b.describe(), b.kind, Special.count, a.count)
    try:
        print(a.kind)
    except AttributeError as e:
        print("AE", e)


class P:
    def __init__(self):
        self.x = 1
    def m(self):
        return 2

def main_c_num():
    x = 7
    y = 2.5
    print(round(y), round(3.5), round(3.14159, 2), round(1234, -2), divmod(x, 2), divmod(-7.5, 2), pow(2, x), pow(3, 4, 5), pow(-2, 3, -5))
    print(hex(x), hex(-255), oct(8), bin(5), chr(65 + x), ord("A"), abs(-y), int("12") + x, float("1.5"))
    p = P()
    print(getattr(p, "x"), getattr(p, "zz", 0), hasattr(p, "x"), hasattr(p, "m"), hasattr(p, "q"), getattr(p, "m")())
    setattr(p, "x", 5)
    print(p.x)
    try:
        getattr(p, "nope")
    except AttributeError as e:
        print("AE", e)
    try:
        round("s")
    except TypeError as e:
        print("TE", e)


def main_c_isinst():
    for v in [1, 2.0, "s", [1], (1,), {"a": 1}, None, True]:
        print(isinstance(v, int), isinstance(v, (int, float)), isinstance(v, tuple), type(v).__name__, type(v) is int)


if __name__ == "__main__":
    main_andor()
    main_c_class()
    main_c_class2()
    main_c_num()
    main_c_isinst()

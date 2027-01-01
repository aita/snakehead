# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The AttributeError of a method that an object lacks comes before the call's arguments run, of every kind of object; a method that is there is looked up once."""


class Plain:
    def there(self, *args):
        return args


class Below(Plain):
    @property
    def made(self):
        print("getter")
        return lambda x: x


def shown(x):
    print("argument", x)
    return x


def gen():
    yield 1


def tries(f):
    try:
        return f()
    except (AttributeError, TypeError, ZeroDivisionError) as e:
        return type(e).__name__, str(e)


def lacking(o):
    print(tries(lambda: o.nothing(shown(1))))
    print(tries(lambda: o.nothing(1 // 0)))
    print(tries(lambda: o.nothing(1, key=shown(2))))
    print(tries(lambda: o.nothing(*[shown(3)])))


for o in [Plain(), Below(), Plain, 1, 2.5, True, None, "s", b"b", bytearray(b"b"), [1], (1,), {1: 2}, {1}, frozenset([1]),
          {1: 2}.keys(), {1: 2}.items(), gen(), range(3), ValueError("x")]:
    lacking(o)


# objects of several classes at one place, some with the method
def each(o):
    return tries(lambda: o.there(shown("each"), 1 + 1))


for o in [Plain(), 1, Below(), None, [], Plain(), None]:
    print(each(o))
for o in [Below(), None]:
    print(tries(lambda: o.made(shown("made"))))


# a value whose type is known, and a method that only some have
text = "text"
data = b"data"
print(tries(lambda: text.append(shown(1))), tries(lambda: data.append(shown(2))))
for o in [[1], {1}, bytearray(b"b"), "s", None]:
    print(tries(lambda: o.append(shown(3))), o)


# set after __init__, and of a name that the program stores elsewhere
class Later:
    pass


later = Later()
print(tries(lambda: later.late(shown(4))))
later.late = lambda x: ("late", x)
print(tries(lambda: later.late(shown(5))))
for o in [Later(), [1], "s", None, 3]:
    print(tries(lambda: o.late(shown(6))))
print(tries(lambda: ValueError("x").add_note(str(shown(7)))))

# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""f(*xs, k=v): v is computed before the call takes the items of xs; with other arguments beside *xs, after."""


def only(*a, end=""):
    return ",".join(list(a)) + end


def both(*a, end="", **k):
    return ",".join(list(a)) + end + str(k)


def grow(xs, x):
    xs.append(x)
    return "g" + x


def put(d, k):
    d[k] = len(d)
    return str(len(d))


class M:
    def only(self, *a, end=""):
        return ",".join(list(a)) + end


names = ["up"]
d = {"z": 1}
m = M()
print(only(*names, end=grow(names, "p")), names)
print(only("x", *names, end=grow(names, "q")), names)
print(only(*names, *names, end=grow(names, "r")), names)
print(both(*names, end=grow(names, "s"), **{"u": grow(names, "t")}), names)
print(both(*names, **d, end=put(d, "y")), d)
print(m.only(*names, end=grow(names, "w")), names)


def of_value(f):
    return f(*names, end=grow(names, "x"))


def of_object(o):
    return o.only(*names, end=grow(names, "y"))


print(of_value(only), of_value(m.only), of_object(m), names)


class Items:
    def __iter__(self):
        yield from ("i", "j")


def say(x):
    print("say", type(x).__name__ if x != "e" else x)
    return x


def call(xs):
    return only(*say(xs), end=say("e"))


for xs in (["a"], ("b", "c"), "de", {"k": 1}, {"s"}, Items(), (x for x in ["g"]), [], 5, None):
    try:
        print(call(xs))
    except TypeError:
        print("TypeError")
print(max(*[3, 1], key=lambda v: -v), sorted(*[[2, 1]], reverse=True))

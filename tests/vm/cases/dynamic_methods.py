# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Every str, list and dict method of dynamic code, on values the compiler does not know.
def text(s):
    return s


def show(what, f, *args, **kwargs):
    try:
        print(what, repr(f(*args, **kwargs)))
    except Exception as e:
        print(what, type(e).__name__, e)


def strs(s, t):
    show("capitalize", s.capitalize)
    show("casefold", t.casefold)
    show("center", s.center, 20, "*")
    show("center", s.center, 20)
    show("count", s.count, "l")
    show("count", s.count, "l", 3)
    show("count", s.count, "l", 3, 5)
    show("endswith", s.endswith, ("x", "d"))
    show("endswith", s.endswith, "llo", 0, 5)
    show("expandtabs", text("a\tb").expandtabs)
    show("expandtabs", text("a\tb").expandtabs, 4)
    show("find", s.find, "o")
    show("find", s.find, "o", 5)
    show("find", s.find, "o", 5, 6)
    show("index", s.index, "zz")
    show("index", s.index, "o", 5)
    for name in ["isalnum", "isalpha", "isascii", "isdecimal", "isdigit", "isidentifier", "islower", "isnumeric",
                 "isprintable", "isspace", "istitle", "isupper"]:
        print(name, [getattr(x, name)() for x in [s, t, "12", " ", "Ab Cd", "ab", "AB", "\u0663"]])
    show("join", text(", ").join, ["a", "b"])
    show("join", text("").join, (c for c in "xyz"))
    show("join", text(",").join, ["a", 1])
    show("ljust", s.ljust, 15, ".")
    show("lower", t.lower)
    show("lstrip", text("  a ").lstrip)
    show("lstrip", text("xxa").lstrip, "x")
    show("partition", s.partition, " ")
    show("partition", s.partition, "?")
    show("removeprefix", s.removeprefix, "Hello")
    show("removesuffix", s.removesuffix, "rld")
    show("replace", s.replace, "l", "L")
    show("replace", s.replace, "l", "L", 2)
    show("rfind", s.rfind, "o")
    show("rfind", s.rfind, "o", 0, 5)
    show("rindex", s.rindex, "o")
    show("rjust", s.rjust, 15)
    show("rpartition", s.rpartition, "o")
    show("rsplit", text("a b c").rsplit, None, 1)
    show("rsplit", text("a,b,c").rsplit, ",", 1)
    show("rstrip", text("a \n").rstrip)
    show("split", text(" a  b ").split)
    show("split", text("a,b,c").split, ",")
    show("split", text("a,b,c").split, ",", 1)
    show("split", text("a,b,c").split, ",", maxsplit=1)
    show("splitlines", text("a\nb\r\nc").splitlines)
    show("splitlines", text("a\nb\r\nc").splitlines, True)
    show("splitlines", text("a\nb").splitlines, keepends=True)
    show("startswith", s.startswith, "He")
    show("startswith", s.startswith, ("x", "He"))
    show("startswith", s.startswith, "llo", 2)
    show("strip", text(" a ").strip)
    show("strip", text("xax").strip, "x")
    show("swapcase", s.swapcase)
    show("title", text("ab cd").title)
    show("translate", s.translate, {108: "L", 111: None, 72: 104})
    show("upper", s.upper)
    show("zfill", text("-5").zfill, 4)
    show("nope", lambda: s.nope())


def lists(xs):
    show("append", xs.append, 3)
    show("copy", xs.copy)
    show("count", xs.count, 1)
    show("extend", xs.extend, (4, 5))
    show("index", xs.index, 4)
    show("index", xs.index, 1, 1)
    show("index", xs.index, 9)
    show("insert", xs.insert, 1, "i")
    show("insert", xs.insert, -100, "f")
    show("pop", xs.pop)
    show("pop", xs.pop, 0)
    show("remove", xs.remove, "i")
    show("remove", xs.remove, "i")
    show("reverse", xs.reverse)
    show("sort", xs.sort)
    show("sort", xs.sort, key=lambda v: -v)
    print(xs)
    show("clear", xs.clear)
    show("pop", xs.pop)
    print(xs)


def dicts(d):
    show("get", d.get, "a")
    show("get", d.get, "z", 0)
    show("items", d.items)
    show("keys", d.keys)
    show("values", d.values)
    show("setdefault", d.setdefault, "c", [])
    show("setdefault", d.setdefault, "n")
    show("pop", d.pop, "n")
    show("pop", d.pop, "zz")
    show("pop", d.pop, "zz", None)
    show("update", d.update, {"a": 9}, b=7)
    show("update", d.update, [("x", 1)])
    show("update", d.update, k=2)
    show("popitem", d.popitem)
    show("copy", d.copy)
    show("fromkeys", dict.fromkeys, "ab", 0)
    show("fromkeys", dict.fromkeys, [1, 2])
    print(d, list(reversed(d)), d | {"q": 1}, d == dict(d))
    show("clear", d.clear)
    show("popitem", d.popitem)


if __name__ == "__main__":
    strs("Hello world", "STRASSE \u00df")
    lists([1, 2])
    dicts({"a": 1, "b": 2})


# str.format() of a format known when it runs
class Point:
    def __init__(self):
        self.x = [1, {"k": 2.5}]
    def __format__(self, s):
        return "P<" + s + ">"


def formatted(f, *a, **k):
    try:
        print(f.format(*a, **k))
    except (ValueError, IndexError, KeyError, AttributeError) as e:
        print(type(e).__name__, e)


def formats(p):
    formatted("{} {} {{}} {}", 1, "a", None)
    formatted("{0}{1}{0}", 1, 2)
    formatted("{a:>5}|{b!r:<6}|{c.x[1][k]:.2f}|{c:zz}", a=1, b="q", c=p)
    formatted("{:{w}.{p}f}", 3.14159, w=8, p=2)
    formatted("{0[1]} {0[0]}", [7, 8])
    for bad in ("{", "}", "{0", "{} {0}", "{0} {}", "{2}", "{zz}", "{0!x}", "{0[1}", "{a.}", "{0.nope}"):
        formatted(bad, 1, a=2)
    s = "{x}-{y[0]}"
    print(s.format_map({"x": 1, "y": "zw"}), s.format(x=1, y=[2]), "{}".format(p), "%s" % "{}".format(3))


formats(Point())

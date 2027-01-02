# snakehead: mode=python
# A format that is one field and nothing beside it gives the object that __str__, __repr__ or __format__ gave: of a class below str
class T(str):
    pass


class Itself(str):
    def __str__(self):
        return self


class Both:
    def __str__(self):
        return T("x")

    def __repr__(self):
        return T("r")


class Shown:
    def __repr__(self):
        return T("shown")


class Formats:
    def __str__(self):
        return "plain"

    def __repr__(self):
        return "repr"

    def __format__(self, spec):
        return T("f" + spec)


class Below(Formats):
    def __format__(self, spec):
        return super().__format__(spec + "!") if spec else T("none")


class Hands:
    """What another object's text is"""

    def __init__(self, of):
        self.of = of

    def __str__(self):
        return f"{self.of}"

    def __repr__(self):
        return "%r" % self.of


def n(x):
    return type(x).__name__, x


e = ""
for a in [
    Both(),
    Shown(),
    T("t"),
    Itself("s"),
    Formats(),
    Below(),
    Hands(Both()),
    Hands(3),
    3,
    2.5,
    None,
    [1],
    "text",
    True,
]:
    print(type(a).__name__)
    print(n(f"{a}"), n(f"{a!s}"), n(f"{a!r}"), n(f"{a!a}"))
    print(n(f"{a:{e}}"), n(f"{a}{e}"), n(f"{a}b"), n(f"{e}{a}"))
    print(
        n("%s" % a),
        n("%s" % (a,)),
        n("%r" % a),
        n("%a" % a),
        n("%s%s" % (a, "")),
        n("%s " % a),
        n("%7s" % a),
    )
    print(n(format(a)), n(format(a, "")), n(str(a)), n(repr(a)))
    print(
        n("{}".format(a)),
        n("{0}".format(a)),
        n("{!s}".format(a)),
        n("{0!r}".format(a)),
        n("{} ".format(a)),
    )

print(
    f"{3:04d}",
    f"{2.5:.2f}",
    f"{Below():>4}",
    format("a", ">3"),
    "%s" % (1,),
    "%s" % {"k": 1},
)
for args in [(1, 2), ()]:
    try:
        print("%s" % args)
    except TypeError as x:
        print(x)

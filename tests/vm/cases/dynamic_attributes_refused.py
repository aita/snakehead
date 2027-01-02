# snakehead: mode=python
# setattr(), delattr(), o.x = v and del o.x of values that take no attributes: CPython's AttributeErrors
def tries(what, *args):
    try:
        what(*args)
        print("ok")
    except AttributeError as e:
        print(e)


def sets(x):
    x.foo = 1


def dels(x):
    del x.foo


class Plain:
    pass


name = "fo" + "o"
for v in [
    3,
    True,
    2.5,
    "s",
    b"b",
    None,
    [1],
    {},
    (1,),
    {1},
    frozenset([1]),
    range(3),
    object(),
]:
    tries(setattr, v, name, 1)
    tries(lambda: setattr(v, "bar", 1))
    tries(lambda: delattr(v, "foo"))
    tries(sets, v)
    tries(dels, v)

tries(lambda: setattr(3, "real", 1))
tries(lambda: setattr(True, "imag", 1))
tries(lambda: setattr(2.5, "real", 1))
tries(lambda: setattr(2.5, "numerator", 1))
tries(lambda: delattr(3, "denominator"))
tries(lambda: setattr([1], "append", 1))
tries(lambda: delattr("s", "upper"))
tries(lambda: delattr(Plain(), "foo"))

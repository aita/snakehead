# snakehead: mode=python
class L(Exception):
    def __str__(self):
        return "loud"

    def __repr__(self):
        return "L!"


def f(x):
    try:
        raise ValueError(x)
    except ValueError as e:
        print(str(e), repr(e), e, [e], f"{e}", {"a": e})


f(L("a"))
f([L("a"), 1])
f((L("a"), 1))
f(KeyError(L("b")))
print(L("c"), [L("c")], repr(L("c")))

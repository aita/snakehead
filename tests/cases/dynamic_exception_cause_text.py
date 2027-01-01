# snakehead: mode=python
# str() and repr() of e.__cause__ and e.__context__, an exception or None, in a program whose exceptions have texts of their own.
class Named(Exception):
    def __str__(self):
        return "named " + str(self.args)


class Shown(Exception):
    def __repr__(self):
        return "<shown>"


def fails(cause):
    try:
        try:
            raise cause
        except Exception as first:
            raise ValueError("outer") from first
    except ValueError as e:
        print(e, "|", e.__cause__, "|", repr(e.__cause__), "|", str(e.__context__), "|", f"{e.__cause__} {e.__cause__!r}")
        return e


for cause in [Named(1, 2), Shown("s"), KeyError("k"), OSError(2, "gone", "a.txt")]:
    fails(cause)
try:
    raise Named("alone")
except Named as e:
    print(e, e.__cause__, repr(e.__context__), [e.__cause__], f"{e.__context__}")


def last(errors):
    return errors[-1]


print(last([Named(3)]), str(last([Named(3), Shown()])), repr(last([Shown()])))

# snakehead: mode=python
"""enumerate(), pow() and round() with their arguments given by name."""


def attempt(f):
    try:
        return f()
    except (TypeError, ValueError) as e:
        return type(e).__name__


class Whole:
    def __round__(self, n=None):
        return "round", n

    def __pow__(self, e, m=None):
        return "pow", e, m


print(list(enumerate(iterable="ab")), list(enumerate(iterable=[1], start=5)), list(enumerate(start=2, iterable=(3,))), list(enumerate("x", start=9)))
print(pow(2, exp=3), pow(base=2, exp=5), pow(2, 10, mod=7), pow(mod=5, exp=3, base=2), pow(3, exp=-1, mod=7), pow(2, 3, mod=None))
print(round(number=2.567), round(number=2.567, ndigits=1), round(2.567, ndigits=2), round(ndigits=None, number=2.5), round(1234, ndigits=-2))
print(round(number=Whole()), round(Whole(), ndigits=None), round(number=Whole(), ndigits=3), pow(Whole(), exp=1), pow(base=Whole(), exp=1, mod=2))
print(attempt(lambda: pow(2, base=3)), attempt(lambda: pow(exp=3)), attempt(lambda: pow(2, 3, power=4)), attempt(lambda: round(ndigits=1)), attempt(lambda: round(1, number=2)))
print(attempt(lambda: list(enumerate(start=1))), attempt(lambda: list(enumerate([1], iterable=[2]))), attempt(lambda: list(enumerate([1], 2, start=3))), attempt(lambda: pow(1, 2, 3, 4)))

# snakehead: mode=python
# An operator of a standard class that does not take the other operand asks that one's reflected method, or is CPython's TypeError.
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
from fractions import Fraction


class M:
    def __radd__(self, o):
        return ("radd", o)

    def __rmul__(self, o):
        return ("rmul", o)

    def __gt__(self, o):
        return True

    def __eq__(self, o):
        return True


def show(f):
    try:
        print(f())
    except (TypeError, ZeroDivisionError) as e:
        print(type(e).__name__, e)


def dates(a, b, c):
    for f in (lambda: a + b, lambda: b + a, lambda: a - b, lambda: 2 * b, lambda: b * 1.5, lambda: b / 2, lambda: b / b, lambda: b // 7,
              lambda: divmod(b, b), lambda: a - a, lambda: a < a, lambda: a == b, lambda: a < c, lambda: b < c, lambda: a - c, lambda: b - a,
              lambda: sum([b, b], b), lambda: sorted([(b, 1), (b / 2, 2)])):
        show(f)


dates(date(2024, 1, 1), timedelta(3), 5)
dates(datetime(2024, 1, 1), timedelta(3), date(2024, 1, 1))
dates(datetime(2024, 1, 1), timedelta(3), datetime(2024, 1, 1, tzinfo=timezone.utc))
for x in (Fraction(1), Decimal(1), timedelta(1), 1, 1.5, "a", [1]):
    y = M()
    print(x + y, x * y, x < y, x == y)
for x in (Fraction(1), Decimal(1), timedelta(1)):
    for y in ("a", None, 2.5):
        show(lambda: x + y)
        show(lambda: x < y)
        show(lambda: y - x)
        print(x == y)
kinds = {"d": Decimal, "f": Fraction, "i": int, "t": timedelta}


def make(k, *a, **kw):
    return kinds[k](*a, **kw)


print(make("d", "1.5"), make("d", 3), make("d", 0.5), make("d", make("d", 2)), make("f", 1, 3), make("f", "2/4"), make("f", 0.25), make("t", hours=2))
print(sum(map(Decimal, ["1.1", "2.2"])), list(map(Fraction, ["1/3", 2])), make("d"), make("f"))

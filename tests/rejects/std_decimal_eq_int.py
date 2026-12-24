# error: 7:11: == of Decimal and int asks Decimal.__eq__, which is not known to answer NotImplemented or False for a value of another type: not supported yet (begin it with `if not isinstance(other, Decimal): return NotImplemented`)
from decimal import Decimal


def f() -> None:
    d = Decimal("0")
    print(d == 0)


f()

# error: 3:18: __slots__ must be identifiers (CPython raises TypeError)
class P:
    __slots__ = ("a b",)


print(P() is P())

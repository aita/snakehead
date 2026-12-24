# error: 3:18: 'x' in __slots__ conflicts with class variable (CPython raises ValueError)
class P:
    __slots__ = ("x",)
    x = 1


print(P().x)

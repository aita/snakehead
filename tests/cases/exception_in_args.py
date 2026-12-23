class A(Exception):
    def __str__(self) -> str:
        return "sA"

    def __repr__(self) -> str:
        return "<A>"


class B(Exception):
    pass


e = A("x")
b = B(e)
print(str(b), repr(b), b)
c = B(e, 1)
print(str(c), repr(c))
print(repr(B([e])), KeyError(e), repr(B(KeyError(e))))

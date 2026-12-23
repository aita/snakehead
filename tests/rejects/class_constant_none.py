# error: 6:5: the type of A.legs is unknown: annotate it (x: T | None = None)
"""None alone does not tell what a subclass may give the constant."""


class A:
    legs = None


print(A.legs is None)

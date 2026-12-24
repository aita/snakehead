# error: 7:40: A.__eq__ is asked for a value of another type, and with it: an Any value must be narrowed before comparing it: test isinstance(x, T) first, as for object (Snakehead is stricter than mypy here)
class A:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, A) or self.n == other


print(A(1) == 1)

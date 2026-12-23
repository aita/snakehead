# error: 10:14: expected str, got int
"""A subclass's value of a constant is of the type the base's has (mypy)."""


class A:
    names = ["a"]


class B(A):
    names = [1]


print(B.names)

# error: 9:1: Incompatible types in assignment (expression has type "int", base class "A" defined the type as "str")
"""A subclass's number where the base's constant is a str (mypy: Incompatible types)."""


class A:
    tag = "a"


class B(A):
    tag = 1


print(B.tag)

# error: 3:5: declaring __doc__ in the body of a class is not supported
class A:
    __doc__: str


print(A().__doc__)

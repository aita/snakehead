# error: 8:23: isinstance() of a C with D: a class is expected
class C:
    pass


type D = C

print(isinstance(C(), D))

# error: 10:1: names is a constant of the class B, and A declares it as a field, which has no value of a class yet: not supported (give it a value there, or leave the declaration out)
class A:
    names: list[str]


class Mid(A):
    pass


class B(Mid):
    names = ["a"]


print(getattr(B(), "names", []))

"""A field a base's __init__ assigns, read through a subclass's instance at the module's top, before
any function made an instance of the base."""
class B:
    def __init__(self, n: int) -> None:
        self.n = n


class C(B):
    pass


class D(C):
    def label(self) -> str:
        return "d" + str(self.n)


c = C(5)
print(c.n)
d = D(7)
print(d.n, d.label())

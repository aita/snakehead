# error: 13:12: this call through B.m gives a by keyword, where the parameter of C.m, which it may call, is x (CPython reads the names of the object's class): give it by position, or name it alike
class B:
    def m(self, a: int, b: int) -> int:
        return a + b


class C(B):
    def m(self, x: int, y: int) -> int:
        return x - y


def f(p: B) -> int:
    return p.m(a=1, b=2)


print(f(C()))

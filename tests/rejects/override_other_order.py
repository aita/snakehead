# error: 8:5: m overrides B.m with its parameters in another order: a is at another place, so a call that gives it by name and one that does not would differ
class B:
    def m(self, a: int, b: int) -> int:
        return a + b


class C(B):
    def m(self, b: int, a: int) -> int:
        return a - b


def f(p: B) -> int:
    return p.m(a=1, b=2)


print(f(C()))

# error: 24:5: f is claimed @noalloc (line 22), but this calls C.m, which appends to a list, which can allocate (line 19)
from snakehead.pragma import noalloc

log: list[int] = []


class A:
    def m(self) -> None:
        pass


class B(A):
    def m(self) -> None:
        pass


class C(B):
    def m(self) -> None:
        log.append(1)


@noalloc
def f(a: A) -> None:
    a.m()

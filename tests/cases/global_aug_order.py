"""An augmented assignment reads a module variable some function rebinds before its right-hand
side runs, as CPython does."""


class C:
    def __init__(self, v: int) -> None:
        self.v = v


gx: int = 10


def bump() -> int:
    global gx
    gx = 100
    return 1


gx += bump()
print(gx)

gv: C = C(10)


def rebind() -> int:
    global gv
    gv = C(100)
    return 1


gv.v += rebind()
print(gv.v)

gl: list[int] = [10]


def rebind_list() -> int:
    global gl
    gl = [100]
    return 1


gl[0] += rebind_list()
print(gl[0])

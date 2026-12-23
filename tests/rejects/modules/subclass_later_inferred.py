# error: 6:5: C.go overrides a method called in a module checked before this one
from late.late_infer import A, run


class C(A):
    def go(self, n):
        return n * 10


print(run(A()), run(C()))

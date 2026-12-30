# super(C, self) in a method of C is super().


class A:
    def __init__(self, n: int) -> None:
        self.n = n

    def m(self) -> str:
        return "A" + str(self.n)


class B(A):
    def __init__(self, n: int) -> None:
        super(B, self).__init__(n + 1)

    def m(self) -> str:
        return "B" + super(B, self).m()


class C(B):
    def __init__(self, n: int) -> None:
        super(C, self).__init__(n * 2)

    def m(self) -> str:
        return "C" + super(C, self).m()


print(A(1).m(), B(1).m(), C(1).m())

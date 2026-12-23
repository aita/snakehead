# expect: B: sA


class A(Exception):
    def __str__(self) -> str:
        return "sA"


class B(Exception):
    pass


raise B(A("x"))

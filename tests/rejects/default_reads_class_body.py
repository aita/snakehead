# error: 7:26: this default reads N, which the class body binds
# (a method's default that is computed)
class C:
    N = 3

    # (CPython reads the class's N)
    def m(self, x: int = N * 2) -> int:
        return x

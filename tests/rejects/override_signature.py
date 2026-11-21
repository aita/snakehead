# error: 8:5: with a different signature
class A:
    def val(self, k: int) -> int:
        return k


class B(A):
    def val(self, k: float) -> int:
        return 2

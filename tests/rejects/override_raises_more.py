# error: 12:5: which A.val does not
class E(Exception):
    pass


class A:
    def val(self) -> int:
        return 1


class B(A):
    def val(self) -> int:
        raise E()

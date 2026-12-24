# error: 18:7: == of A and B asks A.__eq__, which is not known to answer NotImplemented or False for a value of another type: not supported yet (begin it with `if not isinstance(other, A): return NotImplemented`)
class A:
    def __init__(self) -> None:
        self.asked = 0

    def __eq__(self, other: object) -> bool:
        self.asked = self.asked + 1
        if not isinstance(other, A):
            return NotImplemented
        return True


class B:
    pass


a = A()
print(a == B(), a.asked)

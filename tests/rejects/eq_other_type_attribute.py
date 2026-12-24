# error: 10:7: == of A and int asks A.__eq__, which is not known to answer NotImplemented or False for a value of another type: not supported yet (begin it with `if not isinstance(other, A): return NotImplemented`)
class A:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, A) or self.n == other


print(A(1) == 1)

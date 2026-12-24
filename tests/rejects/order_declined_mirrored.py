# error: 14:7: A.__lt__ may return NotImplemented for an object of B, and CPython would then call B.__gt__: not supported yet
class A:
    def __lt__(self, o: "A | B") -> bool:
        if isinstance(o, B):
            return NotImplemented
        return False


class B:
    def __gt__(self, o: A) -> bool:
        return True


print(A() < B())

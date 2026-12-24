# error: 6:9: `return NotImplemented` in __ge__ where the other operand may be any object is not supported yet: annotate it with the types it may have
class V:
    def __ge__(self, other: object) -> bool:
        if isinstance(other, V):
            return True
        return NotImplemented


print(V() >= V())

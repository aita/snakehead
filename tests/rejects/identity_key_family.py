# error: 14:12: A as a dict key or a set element, by its identity, is not supported yet where a class of the same family
class A:
    pass


class B(A):
    def __eq__(self, o: object) -> bool:
        return True

    def __hash__(self) -> int:
        return 1


seen: dict[A, int] = {B(): 1}
print(len(seen))

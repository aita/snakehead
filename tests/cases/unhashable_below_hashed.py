"""A class with an __eq__ and no __hash__ is unhashable, though a class above it has a __hash__."""

class A:
    def __add__(self, o: int) -> "A":
        return self


class H:
    def __hash__(self) -> int:
        return 1


class E(H):
    def __eq__(self, o: object) -> bool:
        return True


try:
    print(len({E(): 1}))
except TypeError:
    print("no key")
try:
    print(hash(E()))
except TypeError as e:
    print(e)


class F(H):
    pass


class G(E):
    def __hash__(self) -> int:
        return 5


hs: list[H] = [H(), E(), F(), G()]
for h in hs:
    try:
        print(hash(h), end=" ")
        print(len({h}))
    except TypeError as e:
        print(e)

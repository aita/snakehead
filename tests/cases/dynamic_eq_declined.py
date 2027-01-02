# snakehead: mode=python
# Each side of == and != is asked once an operator, the subclass's first, where all give NotImplemented.
class A:
    def __eq__(self, other):
        print("A.eq", end=" ")
        return NotImplemented


class B(A):
    def __eq__(self, other):
        print("B.eq", end=" ")
        return NotImplemented


class C:
    def __eq__(self, other):
        print("C.eq", end=" ")
        return NotImplemented

    def __ne__(self, other):
        print("C.ne", end=" ")
        return NotImplemented


class D(C):
    pass


class E(A):
    pass


def f(a, b):
    print(a == b, end=" | ")
    print(b == a, end=" | ")
    print(a != b, end=" | ")
    print(b != a, end=" | ")
    print([a] == [b])


def main():
    xs = [A(), B(), C(), D(), E(), 1, "s", None]
    for a in xs:
        for b in xs:
            f(a, b)


main()

# snakehead: mode=python
# An object's __hash__ is taken as it is in 64 bits, reduced above them.
class U:
    def __init__(self, a, b):
        self.a = a
        self.b = b

    def __hash__(self):
        return hash((self.a, self.b))

    def __eq__(self, o):
        return isinstance(o, U) and self.a == o.a and self.b == o.b


class W:
    def __init__(self, h):
        self.h = h

    def __hash__(self):
        return self.h


def main():
    print(hash(U(1, 2)), hash((U(1, 2), 3)))
    for h in [2**61, 2**61 - 1, 2**63 - 1, -(2**63), 2**63, 2**70 + 5, -(2**65), -1, -2]:
        print(hash(W(h)), hash((W(h), 1)))


main()

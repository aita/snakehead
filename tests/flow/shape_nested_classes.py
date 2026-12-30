# SPDX-License-Identifier: MIT
# Classes in a class's body, found through a value: a class of the name of a base's method, a method of the name of
# a base's such class, and one that only a derived class's object finds.
# holds: main made = run
# holds: main text = str
# holds: main part = Part


class A:
    class Part:
        def __init__(self, n):
            self.n = n

    def run(self):
        return "A.run"

    class made:
        pass


class B(A):
    class run:
        pass

    def made(self):
        return "B.made"


def main():
    kind = B
    made = B().run()
    text = kind().made()
    part = kind.Part(3)
    other = B().Part(4)
    print(type(made).__name__, text, part.n + other.n, A().run())


main()

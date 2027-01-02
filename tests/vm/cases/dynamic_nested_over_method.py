# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class in a class's body under the name of a base's method, and a method under the name of a base's such class, in a file without an Any."""


class A:
    def run(self):
        return "A.run"

    class made:
        pass


class B(A):
    class run:
        pass

    def made(self):
        return "B.made"


x = B().run()
print(type(x) is str, type(x).__name__)


def f():
    x = B().run()
    print(type(x) is str, type(A().made()).__name__, B().made())


f()

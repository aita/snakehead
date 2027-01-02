# SPDX-License-Identifier: MIT
# snakehead: mode=python
# __init__ called again on an object that is made
class A:
    def __init__(self, x, y=2):
        self.x = x
        self.y = y


class B(A):
    pass


def main():
    for c in (A, B):
        o = [c][0](1)
        o.z = 5
        o.__init__(7, y=8)
        print(o.x, o.y, o.z)
        f = o.__init__
        f(3)
        print(o.x, o.y)
        try:
            o.__init__()
        except TypeError as e:
            print(e)


main()

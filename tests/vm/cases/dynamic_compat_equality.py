# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An object equal to None, an int or a str by its own __eq__, alone and inside containers
class A:
    def __init__(self, v):
        self.v = v
    def __eq__(self, other):
        return other is None or other == self.v or isinstance(other, A) and other.v == self.v
class P:
    pass
def a(x):
    return x
def show():
    xs = [A(1), None]
    print(None in xs, xs.count(None), xs == [None, None], [None, None] == xs, xs != [None, None])
    print(a([A(1)]) == [1], a([1]) == [A(1)], a((A(1),)) == (1,), a({"k": A(1)}) == {"k": 1}, a([A(1)]) == [2], a([A("s")]) == ["s"])
    print(1 in a([A(1)]), 2 in a([A(1)]), a([A(1), 3]).index(1), a([A(1), 3]).count(1), a([P()]) == [1], a([P()]) == [None], None in a([P()]))
    x = A(1)
    print(x == None, None == x, x != None, x == 1, 1 == x, x == 5)
show()

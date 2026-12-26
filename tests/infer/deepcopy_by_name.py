# copy.deepcopy() and copy.copy() call a class's methods by their names: a program without hints that never calls them itself.
import copy


class N:
    def __init__(self, n):
        self.n = n

    def __deepcopy__(self, memo):
        print("called")
        return N(self.n)

    def __copy__(self):
        print("copied")
        return N(self.n + 1)


def go(n):
    x = N(n)
    return copy.deepcopy(x)


def deep(f):
    f()


deep(lambda: go(5))
print(go(3).n, copy.copy(N(4)).n)

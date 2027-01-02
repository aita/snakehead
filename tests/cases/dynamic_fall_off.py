# snakehead: mode=python
# A function that returns a value on some paths returns None where it runs past its end.


def sign(x):
    if x > 0:
        return "plus"
    elif x < 0:
        return "minus"


def find(xs, y):
    for i in range(len(xs)):
        if xs[i] == y:
            return i


def tried(s):
    try:
        return int(s)
    except ValueError:
        print("not a number:", s)


class Box:
    def __init__(self, v):
        self.v = v

    def get(self, want):
        if want:
            return self.v


def outer(n):
    def inner(m):
        if m:
            return n

    return [inner(0), inner(1)]


print(sign(2), sign(-1), sign(0))
print(find([1, 2, 3], 2), find([1, 2, 3], 9))
print(tried("12"), tried("x"))
print(Box(5).get(1), Box(5).get(0), outer(3))

# SPDX-License-Identifier: MIT
# snakehead: mode=python
# print() writes what is before a text that code of the program makes, a container's too
import sys


class R:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        print("<", end="")
        if self.n == 0:
            raise ValueError("zero")
        return f"R{self.n}"


class T(R):
    def __str__(self):
        sys.stdout.write("(")
        return "T" + repr(self)


def go(a, b):
    for k in range(6):
        try:
            if k == 0:
                print("a", a, "b", b, "c")
            elif k == 1:
                print("l", [a], (b, 1), {1: a}, sep="-", end="!\n")
            elif k == 2:
                print(a, [b], b, a.n)
            elif k == 3:
                print("x", a, sep="")
            elif k == 4:
                print("x", 1, 2, [a, b], end="\n\n")
            else:
                print(f"{a}{b}", b, "%s %s" % (a, b), "%s %d" % (b, 1), "{} {}".format(a, b))
        except ValueError as e:
            print("|", e)


go(R(1), R(2))
go(T(1), R(0))
go(R(0), T(3))
xs = [R(4), 5]
print("m", xs, xs[0], xs[1])

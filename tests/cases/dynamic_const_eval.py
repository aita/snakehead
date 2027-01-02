# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""eval() and exec() whose text is written in the program (Syntax.Const_eval): the expression or the statements stand in their place."""


class Point:
    def __init__(self, x):
        self.x = x

    def double(self, n):
        return eval("self.x * n + offset")


offset = 10
p = Point(3)
print(eval("p.x + 1"), eval("  1 + " + "2"), eval("[k * 2 for k in range(3)]"), eval(f"p.double(2)"))
FORMULA = "p.x ** 2 + offset"
print(eval(FORMULA) + 1)

exec("total = 0\nfor i in range(5):\n    total += i")
print(total, i)
exec("""
def area(w, h=2):
    return w * h
class Box(Point):
    def half(self):
        return self.x / 2
""")
print(area(4), Box(5).half(), eval("area(w=3)"))


def scaled(a, b):
    exec("print('in', a + b)")
    exec("")
    return eval("a * b") + eval("len('abc')")


print(scaled(2, 5))


def steps(a):
    b = a * 2
    c, d = b, a
    return eval("b + c - d")


print(steps(4))


def raises(x):
    try:
        return eval("x / 0")
    except ZeroDivisionError as e:
        return str(e)


print(raises(1), eval("lambda q: q + offset")(1))
if eval("offset > 5"):
    print("more", eval("'yes' if p.x == 3 else 'no'"))

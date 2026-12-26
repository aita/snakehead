# snakehead: dynamic
# expect: setattr() of a computed name that hides the method 'total' of a 'Kept' is not supported in dynamic code yet
# expect-line: 16
"""Calls of a method are compiled as such where the program is not seen to set an attribute of its name."""


class Kept:
    def total(self):
        return 1

    def go(self):
        return self.total()


def put(o, name, v):
    setattr(o, name, v)


p = Kept()
put(p, "to" + "tal", lambda: 7)
print(p.go())

# snakehead: mode=python
"""vars() of exceptions whose __init__ sets the attributes that an exception holds itself on some of its paths,
and a method of an exception's that an object has another value for."""


class Os(OSError):
    pass


class Below(Os):
    def __init__(self, n):
        self.k = n
        if n > 1:
            self.errno = n
        else:
            self.filename = "f"
            self.errno = 4


class End(StopIteration):
    def __init__(self, n):
        if n:
            self.value = 1
        self.t = 2


for e in [Below(1), Below(3), End(0), End(5)]:
    print(vars(e))


def noted():
    e = Os("a")
    e.add_note = lambda t: print("mine", t)
    e.add_note("n")


noted()

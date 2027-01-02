"""Methods of one module whose results differ from the overridden one's, some of them alike."""


# snakehead: mode=python
class Num:
    def make(self):
        return 1

    def loop(self):
        print(self.make())


class NumA(Num):
    def make(self):
        return "x"


class NumB(Num):
    def make(self):
        return 2


for c in (Num(), NumA(), NumB()):
    c.loop()


class Maybe:
    def make(self):
        pass

    def loop(self):
        print(self.make())


class MA(Maybe):
    def make(self):
        return "x"


class MB(Maybe):
    def make(self):
        print("b")


class MC(MA):
    def make(self):
        print("c")


for c in (Maybe(), MA(), MB(), MC()):
    c.loop()


class Constraint:
    def __init__(self, s):
        self.strength = s

    def choose_method(self, mark):
        raise NotImplementedError()

    def output(self):
        raise NotImplementedError()

    def add(self, mark):
        self.choose_method(mark)
        return self.output()


class Unary(Constraint):
    def __init__(self, v, s):
        super().__init__(s)
        self.v = v
        self.ok = False

    def choose_method(self, mark):
        if self.v != mark:
            self.ok = True
        else:
            self.ok = False

    def output(self):
        return self.v


class Binary(Constraint):
    def choose_method(self, mark):
        return mark

    def output(self):
        return [self.strength]


class Scale(Binary):
    def choose_method(self, mark):
        self.strength += mark


class Edit(Unary):
    def choose_method(self, mark):
        super().choose_method(mark)
        return "edit"


for c in [Unary(1, 2), Binary(3), Scale(4), Edit(5, 6)]:
    print(c.add(1), c.choose_method(5), c.add(1))
try:
    Constraint(1).add(2)
except NotImplementedError as e:
    print("not implemented", e)

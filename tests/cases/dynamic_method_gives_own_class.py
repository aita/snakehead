# snakehead: dynamic
# A method called on an Any, whose result is a class that leads back to the method's own and which a class below
# overrides: the compiler compares the types of the two results (it ran out of memory).
class Value:
    def __init__(self, owner):
        self.owner = owner

    def me(self):
        return Holder()

    def many(self):
        return [self]

    def kind(self):
        return "value"


class Text(Value):
    def me(self):
        return Holder()

    def many(self):
        return [self, self]

    def kind(self):
        return "text"


class Holder:
    def __init__(self):
        self.held = []

    def fill(self):
        self.held = [Value(self), Text(self)]
        return self


def ask(v):
    return "no value" if isinstance(v, int) else (len(v.me().held), len(v.many()), v.kind())


for v in [3] + Holder().fill().held:
    print(ask(v))

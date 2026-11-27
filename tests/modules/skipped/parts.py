"""The base class of the skipped program: its __init__ sets two fields and calls a method a
subclass in the first module overrides."""


class Part:
    def __init__(self, n: int) -> None:
        self.n = n
        self.label = ""
        self.label = self.describe()

    def describe(self) -> str:
        return "part " + str(self.n)


def show(p: Part) -> str:
    return p.label + " / " + str(p.n)

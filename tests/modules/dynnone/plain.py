"""Methods that give None alone, and the calls of them for their values."""

# snakehead: mode=python
from abc import ABC, abstractmethod


class Shape:
    count = 0

    def make(self):
        pass

    def given(self):
        return None

    def of(self, x, scale=1):
        pass

    def quiet(self):
        pass

    @property
    def label(self):
        pass

    @staticmethod
    def unit():
        pass

    @classmethod
    def build(cls, n):
        pass

    def loop(self):
        r = self.make()
        print("made", r)
        return r

    def test(self):
        if self.make():
            return "yes"
        if self.given() is None:
            return "none"
        return "no"

    def passed(self):
        self.quiet()
        self.make()
        return [self.make(), self.of(3), str(self.given())]

    def facts(self):
        return (self.label, self.unit(), self.build(2), type(self).build(1))


class Rule(ABC):
    @abstractmethod
    def choose(self, mark):
        pass

    @abstractmethod
    def output(self):
        pass

    @abstractmethod
    def name(self): ...

    def title(self):
        """What it is called."""

    def names(self):
        return self.name(), self.title()

    def run(self, mark):
        self.choose(mark)
        out = self.output()
        out.append(mark)
        return out

"""Dynamic classes over the bases with hints."""

# snakehead: mode=python
import hinted
import hinted_dyn


class One(hinted.Base):
    def make(self):
        return "x"


def show(b):
    print(b.make())


def one(b: hinted.Base):
    r = b.make()
    print(r)


class Two(hinted_dyn.Base):
    def make(self):
        return "x"

    @staticmethod
    def unit():
        return 7


def run():
    show(One())
    show(hinted.Base())
    one(One())
    One().loop()
    for x in (hinted_dyn.Base(), Two()):
        x.loop()
        x.use()

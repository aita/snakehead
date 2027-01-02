"""A dynamic base with hints."""


# snakehead: mode=python
class Base:
    def make(self) -> None:
        pass

    def loop(self):
        print(self.make())

    @staticmethod
    def unit() -> None:
        pass

    def use(self):
        print(self.unit())

"""A typed base."""


class Base:
    def make(self) -> None:
        pass

    def loop(self) -> None:
        self.make()

# error: 7:22: expected int, got float
class C:
    def __init__(self) -> None:
        self.total = 0

    def add(self) -> None:
        self.total = 1.5


C().add()

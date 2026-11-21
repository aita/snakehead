# error: 7:9: P has no attribute y
class P:
    def __init__(self) -> None:
        self.x = 1

    def move(self) -> None:
        self.y = 2

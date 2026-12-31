# error: 8:5: P has no attribute y
class P:
    def __init__(self) -> None:
        self.x = 1


def move(p: P) -> None:
    p.y = 2


move(P())

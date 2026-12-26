# error: 5:13: self.x is assigned only on some paths
class P:
    def __init__(self, a: int) -> None:
        if a > 0:
            self.x = a
        elif a < 0:
            self.x = -a

# error: 5:13: self.x is assigned only on some paths
class P:
    def __init__(self, a: int) -> None:
        for i in range(a):
            self.x = i

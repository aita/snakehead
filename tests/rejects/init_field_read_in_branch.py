# error: 7:19: self.x may be read before it is assigned
class P:
    def __init__(self, a: int) -> None:
        if a > 0:
            self.x = a
        else:
            print(self.x)
            self.x = 1

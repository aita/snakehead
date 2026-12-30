# error: 9:13: self is used before every field is assigned
class P:
    def __init__(self, a: int) -> None:
        if a > 0:
            self.x = a
            self.y = 1
        else:
            self.x = 1
            self.show()
            self.y = 1

    def show(self) -> None:
        print(self.x)

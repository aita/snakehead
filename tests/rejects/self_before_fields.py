# error: 4:9: self is used before every field is assigned
class P:
    def __init__(self) -> None:
        self.show()
        self.x = 1

    def show(self) -> None:
        print(self.x)

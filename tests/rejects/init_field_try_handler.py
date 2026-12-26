# error: 5:13: self.x is assigned only on some paths
class P:
    def __init__(self, a: str) -> None:
        try:
            self.x = int(a)
        except ValueError:
            print("no")

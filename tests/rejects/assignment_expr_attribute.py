# error: 8:6: cannot use assignment expressions with attribute
class P:
    def __init__(self) -> None:
        self.x = 1


def main(a: P) -> None:
    (a.x := 1)

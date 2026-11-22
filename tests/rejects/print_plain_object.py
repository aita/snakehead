# error: 8:11: printing a C is not supported yet
class C:
    def __init__(self) -> None:
        self.v = 1


def main() -> None:
    print(C())

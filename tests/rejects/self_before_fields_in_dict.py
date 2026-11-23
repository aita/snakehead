# error: 8:22: self is used before every field is assigned
# a dict literal (and a comprehension or a lambda) is looked into too: CPython raises
# AttributeError in size()


class A:
    def __init__(self) -> None:
        self.d = {1: self.size()}
        self.n = 3

    def size(self) -> int:
        return self.n

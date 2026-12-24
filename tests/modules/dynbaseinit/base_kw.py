class B:
    def __init__(self, *, flag: bool = True, n: int = 3) -> None:
        self.flag = flag
        self.n = n

    def show(self, a: int, *, b: str = "b") -> str:
        return f"{self.flag} {self.n} {a} {b}"

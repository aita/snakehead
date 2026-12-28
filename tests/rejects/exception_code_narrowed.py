# error: 9:7: unsupported operand types int | str | None and int
class Exit(SystemExit):
    def __init__(self, code: int) -> None:
        super().__init__(code)
        self.code = code


e = Exit(1)
print(e.code + 1)

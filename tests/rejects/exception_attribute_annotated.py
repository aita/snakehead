# error: 5:9: code is an attribute that Exit has from its built-in base, of the type it has there: assign it without an annotation
class Exit(SystemExit):
    def __init__(self, code: int) -> None:
        super().__init__(code)
        self.code: int = code


print(Exit(1))

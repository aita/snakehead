# error: 5:9: Bad.lineno is an attribute of the built-in SyntaxError, which str() shows: a class below it cannot set it yet (give the field another name)
class Bad(SyntaxError):
    def __init__(self, text: str, line: int) -> None:
        super().__init__(text)
        self.lineno = line


print(Bad("no", 3))

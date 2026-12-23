# error: 7:5: a generic exception class's own __repr__ is not supported yet: repr(e) of a base class's variable cannot call it; define it on a class that is not generic
class Tagged[T](Exception):
    def __init__(self, tag: T, text: str) -> None:
        super().__init__(text)
        self.tag = tag

    def __repr__(self) -> str:
        return "Tagged"


print(repr(Tagged(1, "a")))

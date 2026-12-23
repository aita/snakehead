# A field annotated with a union takes a member's value in __init__ while hints are inferred
# elsewhere in the program (it was "gets int here, and int | None from another call").


class Place(Exception):
    def __init__(self, text: str, pos: int | None = None) -> None:
        self.line: int | None = None
        self.mark: int | str | None = None
        if pos is not None:
            self.line = text.count("\n", 0, pos) + 1
            self.mark = "at"
        super().__init__(text)


def twice(x):
    return x + x


p = Place("ab\ncd", 4)
print(p.line, p.mark, Place("ab").line, twice(3))

# error: 18:12: same is claimed @noalloc (line 16), but this calls Tag.__eq__, which allocates a str (line 10)
from snakehead.pragma import noalloc


class Tag:
    def __init__(self, s: str) -> None:
        self.s = s

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Tag) and self.s + "!" == o.s + "!"

    def __hash__(self) -> int:
        return len(self.s)


@noalloc
def same(a: Tag, b: Tag) -> bool:
    return a == b


print(same(Tag("a"), Tag("b")))

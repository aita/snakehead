# error: 18:12: look is claimed @noalloc (line 16), but this calls Tag.__hash__, which allocates a str (line 13)
from snakehead.pragma import noalloc


class Tag:
    def __init__(self, s: str) -> None:
        self.s = s

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Tag) and self.s == o.s

    def __hash__(self) -> int:
        return len(self.s + "!")


@noalloc
def look(d: dict[Tag, float], k: Tag) -> float:
    return d[k]


print(look({Tag("a"): 1.0}, Tag("a")))

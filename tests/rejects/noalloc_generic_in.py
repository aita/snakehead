# error: 22:12: among is claimed @noalloc (line 20), but this calls has, which calls Tag.__eq__, which allocates a str (line 10)
from snakehead.pragma import noalloc


class Tag:
    def __init__(self, s: str) -> None:
        self.s = s

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Tag) and self.s + "!" == o.s + "!"

    def __hash__(self) -> int:
        return len(self.s)


def has[T](xs: list[T], v: T) -> bool:
    return v in xs


@noalloc
def among(xs: list[Tag], v: Tag) -> bool:
    return has(xs, v)


print(among([Tag("a")], Tag("a")))

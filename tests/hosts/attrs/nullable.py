"""Host properties that may be None and that a script also writes (shapes.stubgen.py): a std::optional of
a value, and a pointer with optional=True, whose None is a null pointer."""

from shapes import Labeled, Point, Tag


class Marked(Labeled):
    """A script class that sets them in its __init__, on self."""

    def __init__(self, tag: Tag | None, limit: float | None) -> None:
        super().__init__(None, 1.0, 1.0)
        self.label = tag
        self.limit = limit
        self.note = "made"

    def clear(self) -> None:
        self.label = None
        self.limit = None


def tag_text(p: Labeled) -> str:
    tag = p.label
    return "no tag" if tag is None else f"tag {tag.id}"


def made(n: int) -> Tag:
    junk = [str(i) for i in range(20)]
    return Tag(n + len(junk) - 20)


def pick(p: Labeled, what: str) -> Labeled:
    print("pick", what)
    return p


def found(n: int) -> Tag | None:
    print("found", n)
    return made(n) if n > 0 else None


def values(p: Point) -> None:
    print(p.limit, p.rank, p.note)
    p.limit = 2.5
    p.rank = 3
    p.note = "a note"
    print(p.limit, p.rank, p.note)
    maybe: float | None = p.limit
    p.limit = None
    print(p.limit is None, maybe)
    p.limit = maybe
    rank = p.rank
    if rank is not None:
        p.rank = rank + 1
    p.note = p.note if p.rank == 0 else None
    print(p.limit, p.rank, p.note is None)
    p.note = ""
    print(p.note is None, p.note == "")
    try:
        p.limit = -1.0
    except ValueError as e:
        print("ValueError:", e, p.limit)
    try:
        p.rank = 2**70
    except OverflowError as e:
        print("OverflowError:", e, p.rank)
    p.rank = None
    print(p.rank)


def objects() -> None:
    p = Labeled()
    print(tag_text(p))
    p.label = made(4)
    for _ in range(3):
        made(1)
    print(tag_text(p), p.tagged())
    other = Labeled(Tag(5))
    p.label = other.label
    print(tag_text(p), p.label is other.label)
    pick(p, "set").label = found(6)
    print(tag_text(p))
    pick(p, "none").label = found(0)
    print(tag_text(p), p.tagged())
    m = Marked(made(7), 1.5)
    print(tag_text(m), m.limit, m.note)
    m.clear()
    print(tag_text(m), m.limit, m.note)
    base: Labeled = Marked(None, None)
    print(tag_text(base), base.limit)
    base.label = made(8)
    print(tag_text(base))


def main() -> None:
    values(Point())
    objects()


if __name__ == "__main__":
    main()

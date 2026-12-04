"""`in`, index(), count() and remove() on a list of objects call each element's __eq__ in
order, as CPython does: the element's own first, the same object without a call.
"""


class Tag:
    def __init__(self, name: str, log: list[str]) -> None:
        self.name = name
        self.log = log

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Tag):
            return NotImplemented
        self.log.append(self.name + "==" + other.name)
        return self.name.lower() == other.name.lower()


def main() -> None:
    log: list[str] = []
    a = Tag("a", log)
    b = Tag("b", log)
    c = Tag("c", log)
    tags = [a, b, c]
    print(Tag("B", log) in tags, log)
    log.clear()
    print(c in tags, log)
    log.clear()
    print(Tag("x", log) not in tags, log)
    log.clear()
    print(tags.index(Tag("C", log)), tags.count(Tag("A", log)), log)
    log.clear()
    tags.remove(Tag("B", log))
    print([t.name for t in tags], log)


if __name__ == "__main__":
    main()

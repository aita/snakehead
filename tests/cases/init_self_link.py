# A field may be given the object itself in __init__ before every field is assigned: a ring of one,
# a list's end that needs no None.


class Link:
    def __init__(self, value: int) -> None:
        self.next: Link = self
        self.prev = self
        self.value = value

    def add(self, value: int) -> "Link":
        new = Link(value)
        new.next = self.next
        new.prev = self
        self.next.prev = new
        self.next = new
        return new


class Named(Link):
    def __init__(self, name: str) -> None:
        super().__init__(0)
        self.owner: Link = self
        self.name = name


def values(ring: Link) -> list[int]:
    out: list[int] = []
    at = ring.next
    while at is not ring:
        out.append(at.value)
        at = at.next
    return out


ring = Link(0)
print(values(ring), ring.next is ring)
for i in range(5):
    ring.prev.add(i * i)
print(values(ring), ring.prev.value, ring.prev.prev.value)

named = Named("n")
named.add(7)
print(named.owner is named, named.name, values(named), values(named.owner))

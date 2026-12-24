# error: 22:12: seen is claimed @noalloc (line 20), but this calls holds, which calls Key.__eq__, which allocates a str (line 10)
from snakehead.pragma import noalloc


class Key:
    def __init__(self, s: str) -> None:
        self.s = s

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Key) and self.s + "!" == o.s + "!"

    def __hash__(self) -> int:
        return len(self.s)


def holds[T](d: dict[T, float], k: T) -> bool:
    return k in d


@noalloc
def seen(d: dict[Key, float], k: Key) -> bool:
    return holds(d, k)


print(seen({Key("a"): 1.0}, Key("a")))

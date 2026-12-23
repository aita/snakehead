"""An __exit__ may return an int, a str or a list: its truth says whether the exception is swallowed."""


class Tries:
    def __init__(self, left: int) -> None:
        self.left = left

    def __enter__(self) -> int:
        return self.left

    def __exit__(self, t: object, v: object, tb: object) -> int:
        self.left -= 1
        return self.left


class Text:
    def __init__(self, s: str) -> None:
        self.s = s

    def __enter__(self) -> None:
        pass

    def __exit__(self, t: object, v: object, tb: object) -> str:
        return self.s


class Items:
    def __init__(self) -> None:
        self.seen: list[str] = []

    def __enter__(self) -> None:
        pass

    def __exit__(self, t: object, v: BaseException | None, tb: object) -> list[str]:
        if v is not None and self.seen:
            self.seen.append(str(v))
        return self.seen


def tries(t: Tries) -> int:
    n = -1
    with t as k:
        n = k
        n = int("a")
        return 5
    return n


def text(s: str) -> str:
    with Text(s):
        raise KeyError(s)
    return "after " + s


t = Tries(3)
for _ in range(4):
    try:
        print(tries(t))
    except ValueError as e:
        print("out", e)
print(text("x"))
try:
    text("")
except KeyError as e:
    print("out", e)
items = Items()
items.seen.append("first")
with items:
    raise OSError("second")
print(items.seen)

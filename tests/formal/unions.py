# Unions: a member as the union, isinstance narrowing, `is None` on a union, early returns.
class Box:
    def __init__(self, n: int) -> None:
        self.n = n


def size(v: int | str) -> int:
    if isinstance(v, int):
        return v
    return len(v)


def or_zero(v: int | None) -> int:
    if v is None:
        return 0
    return v + 1


def pick(flag: bool) -> int | str:
    if flag:
        return 7
    return "seven"


def boxed(v: Box | float) -> int:
    if isinstance(v, Box):
        return v.n
    return 0


def main() -> None:
    print(size(3), size("abc"), or_zero(None), or_zero(4), size(pick(True)), size(pick(False)))
    print(boxed(Box(5)), boxed(1.5))

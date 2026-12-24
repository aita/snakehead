# Tuples: literals, items at a constant index (negative too), unpacking, an object in a tuple.
class Box:
    def __init__(self, n: int) -> None:
        self.n = n


def pair(a: int, b: str) -> tuple[int, str]:
    return (a, b)


def swap(t: tuple[int, str]) -> tuple[str, int]:
    a, b = t
    return (b, a)


def first(t: tuple[int, str]) -> int:
    return t[0] + len(t[-1])


def boxed() -> int:
    b = Box(3)
    t = (b, 1)
    return t[0].n + t[1]


def main() -> None:
    p = pair(1, "xy")
    s = swap(p)
    print(first(p), s[0], s[1], boxed())


if __name__ == "__main__":
    main()

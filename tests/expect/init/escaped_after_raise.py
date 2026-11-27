# expect: AttributeError: 'Late' object has no attribute 'extra'
# expect-line: 36
# expect-cpython: AttributeError
"""follow-up (B2): the base's __init__ stores `self` in a list, then raises; the caller
catches the exception and reads, through the list, a field the subclass would have assigned
after super().__init__(). CPython's AttributeError, not a zero."""


class Refused(Exception):
    pass


class Part:
    def __init__(self, size: int, seen: list["Part"]) -> None:
        self.size = size
        seen.append(self)
        if size < 0:
            raise Refused()


class Late(Part):
    def __init__(self, size: int, seen: list[Part]) -> None:
        super().__init__(size, seen)
        self.extra = size + 1


def main() -> None:
    seen: list[Part] = []
    try:
        Late(-1, seen)
    except Refused:
        print("refused")
    p = seen[0]
    print(p.size)
    if isinstance(p, Late):
        print(p.extra)


if __name__ == "__main__":
    main()

# expect: AttributeError: 'Lazy' object has no attribute 'n'
# expect-line: 23
# expect-cpython: AttributeError
"""item 6: getattr() with a computed name and no default, of a base field the subclass's
__init__ did not have set: CPython's AttributeError, from the object's own bit (an object whose
__init__ ran reads)."""


class Base:
    def __init__(self, n: int) -> None:
        self.n = n


class Lazy(Base):
    def __init__(self, ready: bool) -> None:
        if ready:
            super().__init__(4)


def main() -> None:
    name = "n" + ""
    for ready in [True, False]:
        v = getattr(Lazy(ready), name)
        if isinstance(v, int):
            print(v)


if __name__ == "__main__":
    main()

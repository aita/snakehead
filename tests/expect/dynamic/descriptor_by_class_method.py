# snakehead: mode=python
# expect: y, a descriptor of the class 'Typed', given to a class this way is not supported by Snakehead yet
# A descriptor that a class method stores, as a function gave it


class Typed:
    def __get__(self, obj: object, cls: type | None = None) -> int:
        return 1


def first(xs: list[Typed]) -> Typed:
    return xs[0]


class C:
    y: object = None

    @classmethod
    def put(cls) -> None:
        cls.y = first([Typed()])


C.put()
print("not here")

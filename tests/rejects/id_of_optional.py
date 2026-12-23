# error: 10:11: id() of a value that may be None is not supported yet
"""id() of an optional object: tested `is not None` first."""


class C:
    pass


def show(c: C | None) -> None:
    print(id(c))


show(C())

# error: 6:13: an empty list needs a type: annotate the variable (xs: list[int] = [])
"""An empty list needs a type: items: ClassVar[list[int]] = []."""


class A:
    items = []


print(A.items)

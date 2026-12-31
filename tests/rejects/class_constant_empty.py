# error: 9:7: printing a list[<unknown>] is not supported yet: the type of the elements of A.items could not be determined; add a type annotation
"""An empty list that nothing is put into needs a type: items: ClassVar[list[int]] = []."""


class A:
    items = []


print(A.items)

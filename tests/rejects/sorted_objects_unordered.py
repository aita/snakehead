# error: 6:11: sorted() of a list[A] is not supported yet
class A:
    pass


print(len(sorted([A(), A()])))

# error: 10:16: the type parameter T names list[T] in one class of Lists's chain and T in another: not supported yet; give the type parameter of Lists another name
"""A type parameter named as a base's is the same type in both."""


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x


class Lists[T](Box[list[T]]):
    pass


print(Lists([1]).x)

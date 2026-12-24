# error: 6:5: a type parameter bound by Numeric beside one that is no list of types, in a generic class, is not supported yet: make it the class's only type parameter
from snakehead.types import Numeric


class Named[K, T: Numeric]:
    def __init__(self, key: K, x: T) -> None:
        self.key = key
        self.x = x * 2


print(Named("a", 1).x)

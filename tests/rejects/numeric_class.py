# error: 6:5: a type parameter bound by Numeric, of a generic class or of its method, is not supported yet: write T: (int, float) with the types it takes
from snakehead.types import Numeric


class V[T: Numeric]:
    def __init__(self, x: T) -> None:
        self.x = x * 2


print(V(1).x)

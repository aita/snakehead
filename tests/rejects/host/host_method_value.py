# error: 6:9: a host class's method as a value is not supported yet
from tables import Shelf


def later(s: Shelf) -> None:
    f = s.room
    print(f())

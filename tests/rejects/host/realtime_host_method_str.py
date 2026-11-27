# error: 8:12: calls the host method Shelf.label, whose str result is copied into a new str
from snakehead import realtime
from tables import Shelf


@realtime
def name(s: Shelf) -> str:
    return s.label()

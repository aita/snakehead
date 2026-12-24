# error: 8:12: calls the host method Shelf.label, whose str result is copied into a new str
from snakehead.pragma import noalloc
from tables import Shelf


@noalloc
def name(s: Shelf) -> str:
    return s.label()

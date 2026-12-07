# error: 8:12: calls the host method Shelf.contents, which allocates (@allocates)
from snakehead import noalloc
from tables import Shelf


@noalloc
def snapshot(s: Shelf) -> dict[str, int]:
    return s.contents()

# error: 8:12: calls the host method Shelf.contents, which allocates (@allocates)
from snakehead import realtime
from tables import Shelf


@realtime
def snapshot(s: Shelf) -> dict[str, int]:
    return s.contents()

# error: 8:5: Team.__iter__: Team derives from the host container Pads
from collections.abc import Iterator

from pads import Pad, Pads


class Team(Pads):
    def __iter__(self) -> Iterator[Pad]:
        yield Pad()

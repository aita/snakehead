# error: 6:5: Pads.__getitem__ is not virtual
from pads import Pad, Pads


class Team(Pads):
    def __getitem__(self, index: int) -> Pad:
        return Pad()

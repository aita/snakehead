# error: 6:5: Pads has no __setitem__
from pads import Pad, Pads


def main(pads: Pads, p: Pad) -> None:
    pads[0] = p

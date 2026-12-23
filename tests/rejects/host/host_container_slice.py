# error: 6:11: a slice of a Pads is not supported yet
from pads import Pads


def main(pads: Pads) -> None:
    print(pads[0:1])

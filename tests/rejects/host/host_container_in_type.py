# error: 6:11: comparing int and Pad is not supported
from pads import Pads


def main(pads: Pads) -> None:
    print(1 in pads)

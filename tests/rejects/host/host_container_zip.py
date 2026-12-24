# error: 6:20: a Pads, a host's container, as an iterator
from pads import Pads


def main(pads: Pads) -> None:
    print(list(zip(pads, [1])))

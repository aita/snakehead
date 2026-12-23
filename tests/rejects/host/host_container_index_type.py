# error: 6:16: expected int, got str
from pads import Pads


def main(pads: Pads) -> None:
    print(pads["a"])

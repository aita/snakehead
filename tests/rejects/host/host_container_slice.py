# error: 6:16: a slice of a Pads: its __getitem__ takes no slice
from pads import Pads


def main(pads: Pads) -> None:
    print(pads[0:1])

# error: 6:11: len() of a Plain is not supported yet
from pads import Plain


def main(plain: Plain) -> None:
    print(len(plain))

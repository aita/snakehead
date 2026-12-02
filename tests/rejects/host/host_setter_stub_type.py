# error: handmade_setter.pyi:16: Dial.turn: a host property's setter takes self and one value of the property's type
from handmade_setter import Dial


def main(d: Dial) -> None:
    d.turn = 1

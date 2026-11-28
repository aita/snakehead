# error: handmade_field.pyi:16: Holder.part: a host class's field holds a number, a bool or a tuple of them
from handmade_field import Holder


def main(h: Holder) -> None:
    print(h)

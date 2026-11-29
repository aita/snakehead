# error: 6:5: area is a read-only property of a host class: it cannot be deleted
from shapes import Point


def main(p: Point) -> None:
    del p.area

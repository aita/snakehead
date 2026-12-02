# error: 6:5: zoom is a property of a host class: it cannot be deleted
from shapes import Point


def main(p: Point) -> None:
    del p.zoom

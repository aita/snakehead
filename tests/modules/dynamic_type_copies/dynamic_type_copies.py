# snakehead: mode=python
import shapes
from shapes import Other, Row, Wide, told, width
from shapes import doubled as twice


def through(x):
    return width(x), shapes.width(x, by=3)


def local_name(rowed):
    return rowed(3) if callable(rowed) else rowed


def run(rowed):
    from shapes import rowed as own
    return own(rowed), shapes.rowed("a")


def main():
    print(width(3), width("abc"), width(1.5), shapes.width("ab", 5), shapes.width(4))
    print(through(2), through("abc"), twice(5), twice("ab"))
    print(told(True), told(7), told(3.0), told(b"a"), told((1, 2)), told("s"))
    print(local_name(5), local_name(str))
    for row in (Row(), Wide()):
        print(row.add_cell(2), row.add_cell("abc"), Row.add_cell(row, 5))
    print(Other().take(5), Other().take("a"))
    print(run(1), run("b"))


main()

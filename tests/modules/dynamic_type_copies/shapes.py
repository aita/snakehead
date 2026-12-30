# snakehead: dynamic
"""Functions that the modules around it call with several types."""


def width(x, by=2):
    if isinstance(x, (int, float)):
        return x * by
    return len(x) * by


def doubled(x):
    """Calls another of its kind: the copy's type is passed on."""
    return width(x, 4) + 1 if isinstance(x, int) else width(x)


# five types: four copies, and the last call that comes keeps the function as it is written
def told(x):
    if isinstance(x, bool):
        return "bool"
    if isinstance(x, int):
        return f"int {x & 6}"
    if isinstance(x, float):
        return f"float {x / 2}"
    if isinstance(x, bytes):
        return f"bytes {x[0]}"
    if isinstance(x, tuple):
        return f"tuple {len(x)}"
    return "str " + x


class Row:
    def __init__(self):
        self.cells = 0

    def add_cell(self, x):
        self.cells += x if isinstance(x, int) else len(x)
        return self.cells


class Wide(Row):
    pass


# has the method's name for its own attribute
class Other:
    def __init__(self):
        self.put_in = str

    def take(self, x):
        return self.put_in(x)


def rowed(x):
    return x + 1 if isinstance(x, int) else x + "1"

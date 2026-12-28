# error: 7:5: a NamedTuple's field cannot start with an underscore: _y
from typing import NamedTuple


class Point(NamedTuple):
    x: int
    _y: int

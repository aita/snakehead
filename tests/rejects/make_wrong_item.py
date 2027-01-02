# error: 3:23: expected int, got str
from snakehead.types import make
xs = make(list[int], ["a"])

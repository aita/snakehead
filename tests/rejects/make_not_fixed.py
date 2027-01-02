# error: 3:22: make() with fixed_type=False is for python mode
from snakehead.types import make
xs = make(list[int], fixed_type=False)

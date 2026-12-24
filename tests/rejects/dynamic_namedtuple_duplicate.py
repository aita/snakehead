# error: 5:21: Encountered duplicate field name: 'x' (CPython raises ValueError)
# snakehead: dynamic
from collections import namedtuple

P = namedtuple("P", "x x")

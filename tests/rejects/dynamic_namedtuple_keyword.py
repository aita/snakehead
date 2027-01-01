# error: 5:21: Type names and field names cannot be a keyword: 'class' (CPython raises ValueError)
# snakehead: mode=python
from collections import namedtuple

P = namedtuple("P", "class y")

# error: 3:10: an Any value where int is expected
from lib import python_hints
n: int = python_hints.whole(2)

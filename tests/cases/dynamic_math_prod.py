# snakehead: mode=python
"""math.prod of numbers of several types."""
import math
def p(xs): return math.prod(xs)
print(p([1, 2.5]), p([]), p([2, 3]), math.prod([1, 2, 3]), math.prod([2.0], start=3), math.perm(5, 2), math.dist([0, 0], [3, 4]), math.fsum([.1] * 10))

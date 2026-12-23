# error: 6:9: a generator expression here is not supported yet
from collections import deque


d = deque([1])
d.extend(x + 1 for x in [1, 2])

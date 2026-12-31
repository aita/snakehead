"""An int given to an object of collections that holds floats, which CPython keeps: warned of as one given to a list is."""
from collections import defaultdict, deque

q: deque[float] = deque([1.0])
q.append(2)
q.extend([3])
more = [4, 5]
q.extend(more)
p: deque[float] = deque(more)
d: defaultdict[str, float] = defaultdict(float)
d["a"] = 6
print(q, p, d)

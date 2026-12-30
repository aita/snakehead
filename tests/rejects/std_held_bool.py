# error: 8:10: expected int, got bool: a bool where an int is expected is not supported yet
# mypy accepts it; CPython keeps the bool, and the deque prints as deque([True]), where a compiled deque[int]
# would hold 1.
from collections import deque

q: deque[int] = deque()
flag = len("ab") > 1
q.append(flag)
print(q)

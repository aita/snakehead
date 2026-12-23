# error: 5:7: comparing deque[int] is not supported yet
from collections import deque


print(deque([1]) < deque([2]))

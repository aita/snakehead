# error: 3:32: a thread pool in dynamic code is not supported yet: its Future is generic, which no Any holds (write the module that uses it with type hints)
# snakehead: mode=python
from concurrent.futures import ThreadPoolExecutor

print(ThreadPoolExecutor(2).submit(len, "x").result())

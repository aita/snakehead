# error: 2:32: ProcessPoolExecutor is not supported: a program starts no processes (ThreadPoolExecutor, or InterpreterPoolExecutor for jobs on heaps of their own)
from concurrent.futures import ProcessPoolExecutor

print(ProcessPoolExecutor(2).submit(len, "x").result())

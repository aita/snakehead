# snakehead: mode=python
"""An int or a bool put into a queue that held floats, or ints, first: it stays what it is."""
import queue

q = queue.Queue()
q.put(0.5)
q.put(2**60 + 1)
q.put(True)
print(q.get(), q.get(), q.get())
n = queue.Queue()
n.put(1)
n.put(True)
print(n.get(), n.get())
s = queue.LifoQueue()
s.put(0.5)
s.put_nowait(2)
print(s.get(), s.get())
t = queue.SimpleQueue()
t.put(0.5)
t.put(3)
print(t.get(), t.get())

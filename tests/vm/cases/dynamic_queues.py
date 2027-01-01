# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""queue in dynamic code: items of any kind, PriorityQueue, a class below Queue."""
import queue, threading
from queue import Queue, Empty
q = queue.Queue()
q.put(1); q.put("a"); q.put([2])
print(q.qsize(), q.get(), q.get(), q.get(), q.empty())
try: q.get_nowait()
except queue.Empty as e: print("empty", repr(e))
p = queue.PriorityQueue()
for x in (3, 1, 2): p.put((x, str(x)))
print([p.get() for _ in range(3)])
l: queue.LifoQueue[int] = queue.LifoQueue(maxsize=2)
l.put(1); l.put(2)
try: l.put(3, timeout=0.01)
except queue.Full: print("full")
print(l.get(), isinstance(l, queue.Queue), type(l))
s = queue.SimpleQueue(); s.put({1: 2}); print(s.get(), s.empty())
q = queue.Queue()
def work():
    while (x := q.get()) is not None: print("got", x); q.task_done()
    q.task_done()
t = threading.Thread(target=work); t.start()
for x in (1, 2.5, None): q.put(x)
q.join(); t.join(); print("done")
class Mine(Queue[int]):
    def _put(self, item): super()._put(item * 2)
m = Mine(); m.put(4); print(m.get())
q.shutdown()
try: q.put(1)
except queue.ShutDown: print("down")

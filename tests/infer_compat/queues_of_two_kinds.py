# differs: typed dynamic
# generic objects of the library in one dict: an error
import queue
qs = {"f": queue.Queue(), "l": queue.LifoQueue()}
for q in qs.values():
    q.put(1); q.put(2); print(q.get())

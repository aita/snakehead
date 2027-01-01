# snakehead: mode=python
# A queue.Queue() whose items no argument tells, and threads.
import threading, queue, time, random, collections
q = queue.Queue(); results = []
def worker():
    while True:
        item = q.get()
        if item is None: break
        results.append(item ** 2); q.task_done()
ts = [threading.Thread(target=worker) for _ in range(3)]
for t in ts: t.start()
for i in range(10): q.put(i)
q.join()
for _ in ts: q.put(None)
for t in ts: t.join()
print(sorted(results))

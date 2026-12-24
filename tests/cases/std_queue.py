# queue: Queue, LifoQueue and SimpleQueue, alone and between threads, against CPython.
import queue
from queue import Empty, Full, LifoQueue, Queue
from threading import Thread


def alone() -> None:
    q: Queue[int] = Queue(2)
    q.put(1)
    q.put_nowait(2)
    print(q.qsize(), q.empty(), q.full(), q.maxsize)
    for attempt in [0, 1]:
        try:
            if attempt == 0:
                q.put(3, False)
            else:
                q.put(3, timeout=0.01)
        except Full:
            print("full")
    print(q.get(), q.get_nowait(), q.empty())
    for attempt in [0, 1]:
        try:
            print(q.get_nowait() if attempt == 0 else q.get(timeout=0.01))
        except Empty:
            print("empty")
    try:
        q.get(timeout=-1.0)
    except ValueError as e:
        print(e)
    q.task_done()
    q.task_done()
    q.join()
    try:
        q.task_done()
    except ValueError as e:
        print(e)


def orders() -> None:
    lifo: LifoQueue[str] = LifoQueue()
    simple: queue.SimpleQueue[float] = queue.SimpleQueue()
    for i, word in enumerate(["c", "a", "b"]):
        lifo.put(word)
        simple.put(i / 2)
    print([lifo.get() for _ in range(3)])
    print([simple.get() for _ in range(3)], simple.empty(), simple.qsize())
    try:
        simple.get_nowait()
    except Empty:
        print("empty")
    for block in [False, True]:
        try:
            simple.get(block, -1.0)
        except Empty:
            print("empty")
        except ValueError as e:
            print(e)


def shut() -> None:
    q: Queue[int] = Queue()
    q.put(1)
    q.shutdown()
    try:
        q.put(2)
    except queue.ShutDown:
        print("shut")
    print(q.get())
    try:
        q.get()
    except queue.ShutDown:
        print("shut")


work: Queue[int] = Queue(3)
results: Queue[int] = Queue()


def worker() -> None:
    while True:
        try:
            item = work.get()
        except queue.ShutDown:
            return
        results.put(item * item)
        work.task_done()


def threads() -> None:
    workers = [Thread(target=worker) for _ in range(4)]
    for t in workers:
        t.start()
    for i in range(200):
        work.put(i)
    work.join()
    work.shutdown()
    for t in workers:
        t.join()
    print(results.qsize(), sum([results.get() for _ in range(200)]))


alone()
orders()
shut()
threads()

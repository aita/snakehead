# snakehead: mode=python
"""heapq's functions given what is no list: CPython's TypeError, before anything is changed."""
import heapq


def attempt(f, *args):
    try:
        return f(*args)
    except Exception as e:
        return type(e).__name__, str(e)


for bad in (None, 5, (3, 1), "ba", {1: 2}):
    print([attempt(f, bad, 1) for f in (heapq.heappush, heapq.heapreplace, heapq.heappushpop)])
    print([attempt(f, bad) for f in (heapq.heappop, heapq.heapify)])
    print([attempt(f, bad, 1) for f in (heapq.heappush_max, heapq.heapreplace_max, heapq.heappushpop_max)])
    print([attempt(f, bad) for f in (heapq.heappop_max, heapq.heapify_max)])
h = []
print(attempt(heapq.heappush, h, None), h, attempt(heapq.heappush, h, None), attempt(heapq.heappop, []))
xs = [3, 1.5, 2]
heapq.heapify(xs)
print(heapq.heappop(xs), heapq.heappushpop(xs, 0), heapq.heapreplace(xs, 9), sorted(xs))

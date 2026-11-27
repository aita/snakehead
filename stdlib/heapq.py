"""heapq: heap queue functions on lists, CPython 3.14's algorithm.

The values are compared with < only, as CPython's heapq compares them: the types snakehead.Ordered
admits (those sorted() orders). Not yet (COMPILER.md, Not yet): merge(); nlargest() and
nsmallest() of an iterable other than a list, and with key= (a key of another type than the
elements needs generic overloads); 3.14's max-heap functions (heappush_max...), which the
typeshed of the mypy in use does not know yet.
"""

from snakehead import Ordered

__all__ = [
    "heappush", "heappop", "heapify", "heapreplace", "heappushpop", "nlargest", "nsmallest",
]


def heappush[T: Ordered](heap: list[T], item: T, /) -> None:
    """Push item onto heap, maintaining the heap invariant."""
    heap.append(item)
    _siftdown(heap, 0, len(heap) - 1)


def heappop[T: Ordered](heap: list[T], /) -> T:
    """Pop the smallest item off the heap, maintaining the heap invariant."""
    lastelt = heap.pop()  # an empty heap: IndexError, as CPython's
    if heap:
        returnitem = heap[0]
        heap[0] = lastelt
        _siftup(heap, 0)
        return returnitem
    return lastelt


def heapreplace[T: Ordered](heap: list[T], item: T, /) -> T:
    """Pop and return the current smallest value, and add the new item."""
    returnitem = heap[0]  # an empty heap: IndexError, as CPython's
    heap[0] = item
    _siftup(heap, 0)
    return returnitem


def heappushpop[T: Ordered](heap: list[T], item: T, /) -> T:
    """Fast version of a heappush followed by a heappop."""
    if heap and heap[0] < item:
        returnitem = heap[0]
        heap[0] = item
        _siftup(heap, 0)
        return returnitem
    return item


def heapify[T: Ordered](heap: list[T], /) -> None:
    """Transform list into a heap, in-place, in O(len(heap)) time."""
    n = len(heap)
    for i in reversed(range(n // 2)):
        _siftup(heap, i)


def nsmallest[T: Ordered](n: int, iterable: list[T]) -> list[T]:
    """The n smallest elements: sorted(iterable)[:n], which CPython's heap of decorated
    elements gives (equal elements in their order in iterable)."""
    if n <= 0:
        return []
    return sorted(iterable)[:n]


def nlargest[T: Ordered](n: int, iterable: list[T]) -> list[T]:
    """The n largest elements: sorted(iterable, reverse=True)[:n], which CPython's heap of
    decorated elements gives (equal elements in their order in iterable)."""
    if n <= 0:
        return []
    return sorted(iterable, reverse=True)[:n]


# -- the sifts (CPython's _siftdown and _siftup) ------------------------------------------


def _siftdown[T: Ordered](heap: list[T], startpos: int, pos: int) -> None:
    newitem = heap[pos]
    while pos > startpos:
        parentpos = (pos - 1) >> 1
        parent = heap[parentpos]
        if newitem < parent:
            heap[pos] = parent
            pos = parentpos
            continue
        break
    heap[pos] = newitem


def _siftup[T: Ordered](heap: list[T], pos: int) -> None:
    endpos = len(heap)
    startpos = pos
    newitem = heap[pos]
    childpos = 2 * pos + 1
    while childpos < endpos:
        rightpos = childpos + 1
        if rightpos < endpos and not heap[childpos] < heap[rightpos]:
            childpos = rightpos
        heap[pos] = heap[childpos]
        pos = childpos
        childpos = 2 * pos + 1
    heap[pos] = newitem
    _siftdown(heap, startpos, pos)

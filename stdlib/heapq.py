"""heapq: heap queue functions on lists, CPython 3.14's algorithm.

The values are compared with < only, as CPython's heapq compares them: the types snakehead.Ordered
admits (those sorted() orders). Not yet (COMPILER.md, Not yet): key= of merge(), nsmallest()
and nlargest() (a key of another type than the elements needs generic overloads).

Adapted from CPython 3.14's Lib/heapq.py (original code by Kevin O'Connor, augmented by Tim
Peters and Raymond Hettinger): the push, pop, replace and heapify functions, their max-heap
forms, the sifts, merge() and some docstrings. Copyright (c) 2001 Python Software Foundation;
All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; merge()
adapted: its heap entries are indices into three lists, with sifts of their own; nsmallest() and
nlargest() as slices of sorted(); no key=.
"""

from collections.abc import Iterable, Iterator

from snakehead import Ordered

__all__ = [
    "heappush", "heappop", "heapify", "heapreplace", "heappushpop", "nlargest", "nsmallest",
    "merge", "heappush_max", "heappop_max", "heapify_max", "heapreplace_max", "heappushpop_max",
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


def nsmallest[T: Ordered](n: int, iterable: Iterable[T]) -> list[T]:
    """The n smallest elements: sorted(iterable)[:n], which CPython's heap of decorated
    elements gives (equal elements in their order in iterable)."""
    if n <= 0:
        return []
    return sorted([x for x in iterable])[:n]


def nlargest[T: Ordered](n: int, iterable: Iterable[T]) -> list[T]:
    """The n largest elements: sorted(iterable, reverse=True)[:n], which CPython's heap of
    decorated elements gives (equal elements in their order in iterable)."""
    if n <= 0:
        return []
    return sorted([x for x in iterable], reverse=True)[:n]


def merge[T: Ordered](*iterables: Iterable[T], reverse: bool = False) -> Iterator[T]:
    """The sorted inputs merged into one sorted output (with reverse, inputs sorted from the
    largest): CPython's heap of [value, order, iterator] entries, kept here as indices into
    three lists, so equal values come in the order of their iterables."""
    direction = -1 if reverse else 1
    values: list[T] = []
    orders: list[int] = []
    sources: list[Iterator[T]] = []
    h: list[int] = []
    order = 0
    for iterable in iterables:
        it = iter(iterable)
        first = _take(it)
        if len(first) == 1:
            h.append(len(values))
            values.append(first[0])
            orders.append(order * direction)
            sources.append(it)
        order += 1
    for i in reversed(range(len(h) // 2)):
        _merge_siftup(h, i, values, orders, reverse)
    while len(h) > 1:
        s = h[0]
        yield values[s]
        got = _take(sources[s])
        if len(got) == 1:
            values[s] = got[0]
            _merge_siftup(h, 0, values, orders, reverse)
        else:
            last = h.pop()
            if h:
                h[0] = last
                _merge_siftup(h, 0, values, orders, reverse)
    if h:
        s = h[0]
        yield values[s]
        for x in sources[s]:
            yield x


# -- max-heap functions (3.14) --------------------------------------------------------------


def heappush_max[T: Ordered](heap: list[T], item: T, /) -> None:
    """Push item onto max heap, maintaining the heap invariant."""
    heap.append(item)
    _siftdown_max(heap, 0, len(heap) - 1)


def heappop_max[T: Ordered](heap: list[T], /) -> T:
    """Pop the largest item off the max heap, maintaining the heap invariant."""
    lastelt = heap.pop()  # an empty heap: IndexError, as CPython's
    if heap:
        returnitem = heap[0]
        heap[0] = lastelt
        _siftup_max(heap, 0)
        return returnitem
    return lastelt


def heapreplace_max[T: Ordered](heap: list[T], item: T, /) -> T:
    """Pop and return the current largest value, and add the new item."""
    returnitem = heap[0]  # an empty heap: IndexError, as CPython's
    heap[0] = item
    _siftup_max(heap, 0)
    return returnitem


def heappushpop_max[T: Ordered](heap: list[T], item: T, /) -> T:
    """Fast version of a heappush_max followed by a heappop_max."""
    if heap and item < heap[0]:
        returnitem = heap[0]
        heap[0] = item
        _siftup_max(heap, 0)
        return returnitem
    return item


def heapify_max[T: Ordered](heap: list[T], /) -> None:
    """Transform list into a max heap, in-place, in O(len(heap)) time."""
    n = len(heap)
    for i in reversed(range(n // 2)):
        _siftup_max(heap, i)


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


def _siftdown_max[T: Ordered](heap: list[T], startpos: int, pos: int) -> None:
    newitem = heap[pos]
    while pos > startpos:
        parentpos = (pos - 1) >> 1
        parent = heap[parentpos]
        if parent < newitem:
            heap[pos] = parent
            pos = parentpos
            continue
        break
    heap[pos] = newitem


def _siftup_max[T: Ordered](heap: list[T], pos: int) -> None:
    endpos = len(heap)
    startpos = pos
    newitem = heap[pos]
    childpos = 2 * pos + 1
    while childpos < endpos:
        rightpos = childpos + 1
        if rightpos < endpos and not heap[rightpos] < heap[childpos]:
            childpos = rightpos
        heap[pos] = heap[childpos]
        pos = childpos
        childpos = 2 * pos + 1
    heap[pos] = newitem
    _siftdown_max(heap, startpos, pos)


# -- merge()'s heap: its entries are indices into values and orders, and entry a comes before
# b as CPython's lists [value, order, ...] compare (the values unless they are equal, then the
# orders); reverse swaps them, as the max-heap sifts do ------------------------------------


def _merge_before[T: Ordered](values: list[T], orders: list[int], a: int, b: int, reverse: bool) -> bool:
    x = b if reverse else a
    y = a if reverse else b
    if values[x] == values[y]:
        return orders[x] < orders[y]
    return values[x] < values[y]


def _merge_siftdown[T: Ordered](h: list[int], startpos: int, pos: int, values: list[T], orders: list[int],
                                reverse: bool) -> None:
    newitem = h[pos]
    while pos > startpos:
        parentpos = (pos - 1) >> 1
        parent = h[parentpos]
        if _merge_before(values, orders, newitem, parent, reverse):
            h[pos] = parent
            pos = parentpos
            continue
        break
    h[pos] = newitem


def _merge_siftup[T: Ordered](h: list[int], pos: int, values: list[T], orders: list[int], reverse: bool) -> None:
    endpos = len(h)
    startpos = pos
    newitem = h[pos]
    childpos = 2 * pos + 1
    while childpos < endpos:
        rightpos = childpos + 1
        if rightpos < endpos and not _merge_before(values, orders, h[childpos], h[rightpos], reverse):
            childpos = rightpos
        h[pos] = h[childpos]
        pos = childpos
        childpos = 2 * pos + 1
    h[pos] = newitem
    _merge_siftdown(h, startpos, pos, values, orders, reverse)


def _take[T](it: Iterator[T]) -> list[T]:
    for x in it:
        return [x]
    return []

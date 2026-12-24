# SPDX-License-Identifier: MIT AND PSF-2.0
"""heapq: heap queue functions on lists, CPython 3.14's algorithm.

The values are compared with < only, as CPython's heapq compares them: the types snakehead.Ordered
admits (those sorted() orders), and, in the five functions of a min-heap, objects whose class defines
__lt__, for which the compiler calls the functions at the end, `less` being `lambda a, b: a < b`
(Check.objects_function). Not yet (COMPILER.md, Not yet): key= of merge(), nsmallest()
and nlargest() (a key of another type than the elements needs generic overloads).

Adapted from CPython 3.14's Lib/heapq.py (original code by Kevin O'Connor, augmented by Tim
Peters and Raymond Hettinger): the push, pop, replace and heapify functions, their max-heap
forms, the sifts, merge() and the docstrings (those of the functions CPython writes in C from
Modules/_heapqmodule.c). Copyright (c) 2001 Python Software Foundation;
All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; merge()
adapted: its heap entries are indices into three lists, with sifts of their own; nsmallest() and
nlargest(): min() or max() for n == 1, sorted() for n at least the length, else CPython's heap of
(element, order) entries kept as indices on merge()'s sifts, sorted at the end through float ranks
(an element not equal to itself, a nan, keyed by a nan); no key=.
"""

from collections.abc import Callable, Iterable, Iterator

from snakehead.types import Ordered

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
    if len(heap) == 0:
        raise IndexError("index out of range")  # CPython's _heapq message
    lastelt = heap.pop()
    if heap:
        returnitem = heap[0]
        heap[0] = lastelt
        _siftup(heap, 0)
        return returnitem
    return lastelt


def heapreplace[T: Ordered](heap: list[T], item: T, /) -> T:
    """Pop and return the current smallest value, and add the new item.

    This is more efficient than heappop() followed by heappush(), and can be
    more appropriate when using a fixed-size heap.  Note that the value
    returned may be larger than item!  That constrains reasonable uses of
    this routine unless written as part of a conditional replacement:

        if item > heap[0]:
            item = heapreplace(heap, item)
    """
    if len(heap) == 0:
        raise IndexError("index out of range")  # CPython's _heapq message
    returnitem = heap[0]
    heap[0] = item
    _siftup(heap, 0)
    return returnitem


def heappushpop[T: Ordered](heap: list[T], item: T, /) -> T:
    """Push item on the heap, then pop and return the smallest item from the heap.

    The combined action runs more efficiently than heappush() followed by
    a separate call to heappop().
    """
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
    """Find the n smallest elements in a dataset.

    Equivalent to:  sorted(iterable, key=key)[:n]

    Snakehead: no key function yet (see the module docstring).
    """
    # The n smallest elements, by CPython's nsmallest: min() for n == 1, sorted(iterable)[:n]
    # for n at least the length, else its max-heap of (element, order) entries, sorted at the end.
    # The entries compare by value, as CPython's tuples do: the elements unless they are equal (==),
    # then the orders; so a nan among them is placed as CPython places it.
    if n <= 0:
        return []
    items = [x for x in iterable]
    if n == 1:
        return [min(items)] if items else []
    if n >= len(items):
        return sorted(items)[:n]
    values = items[:n]
    orders = [i for i in range(n)]
    h = [i for i in range(n)]
    for i in reversed(range(n // 2)):
        _merge_siftup(h, i, values, orders, True)
    top = values[h[0]]
    order = n
    for elem in items[n:]:
        if elem < top:  # heapreplace_max
            values[h[0]] = elem
            orders[h[0]] = order
            _merge_siftup(h, 0, values, orders, True)
            top = values[h[0]]
            order += 1
    return _sorted_entries(h, values, orders, False)


def nlargest[T: Ordered](n: int, iterable: Iterable[T]) -> list[T]:
    """Find the n largest elements in a dataset.

    Equivalent to:  sorted(iterable, key=key, reverse=True)[:n]

    Snakehead: no key function yet (see the module docstring).
    """
    # The n largest elements, by CPython's nlargest: max() for n == 1, sorted(iterable,
    # reverse=True)[:n] for n at least the length, else its min-heap of (element, order) entries
    # with the orders 0, -1, -2, ..., sorted with reverse=True at the end, compared as in
    # nsmallest.
    if n <= 0:
        return []
    items = [x for x in iterable]
    if n == 1:
        return [max(items)] if items else []
    if n >= len(items):
        return sorted(items, reverse=True)[:n]
    values = items[:n]
    orders = [-i for i in range(n)]
    h = [i for i in range(n)]
    for i in reversed(range(n // 2)):
        _merge_siftup(h, i, values, orders, False)
    top = values[h[0]]
    order = -n
    for elem in items[n:]:
        if top < elem:  # heapreplace
            values[h[0]] = elem
            orders[h[0]] = order
            _merge_siftup(h, 0, values, orders, False)
            top = values[h[0]]
            order -= 1
    return _sorted_entries(h, values, orders, True)


def _sorted_entries[T: Ordered](h: list[int], values: list[T], orders: list[int], reverse: bool) -> list[T]:
    """CPython's result.sort() of the heap's entries, h in heap order. An entry holding a nan
    (an element not equal to itself) is neither before nor after any entry; the others are in
    one order, (element, order). So each entry is keyed by its rank in that order, as a float,
    and a nan entry by a nan: the sort of those keys makes every comparison CPython's sort makes
    of the entries, with the same outcome."""
    ranked = sorted([e for e in h if values[e] == values[e]], key=lambda e: (values[e], orders[e]))
    rank = [float("nan") for _ in values]
    for r in range(len(ranked)):
        rank[ranked[r]] = float(r)
    entries = [e for e in h]
    entries.sort(key=lambda e: rank[e], reverse=reverse)
    return [values[e] for e in entries]


def merge[T: Ordered](*iterables: Iterable[T], reverse: bool = False) -> Iterator[T]:
    """Merge multiple sorted inputs into a single sorted output.

    Similar to sorted(itertools.chain(*iterables)) but returns a generator,
    does not pull the data into memory all at once, and assumes that each of
    the input streams is already sorted (smallest to largest).

    >>> list(merge([1,3,5,7], [0,2,4,8], [5,10,15,20], [], [25]))
    [0, 1, 2, 3, 4, 5, 5, 7, 8, 10, 15, 20, 25]

    If *key* is not None, applies a key function to each element to determine
    its sort order.

    >>> list(merge(['dog', 'horse'], ['cat', 'fish', 'kangaroo'], key=len))
    ['dog', 'cat', 'fish', 'horse', 'kangaroo']

    Snakehead: no key function yet (see the module docstring).
    """
    # The sorted inputs merged into one sorted output (with reverse, inputs sorted from the
    # largest): CPython's heap of [value, order, iterator] entries, kept here as indices into
    # three lists, so equal values come in the order of their iterables.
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
    """Maxheap variant of heappop."""
    if len(heap) == 0:
        raise IndexError("index out of range")  # CPython's _heapq message
    lastelt = heap.pop()
    if heap:
        returnitem = heap[0]
        heap[0] = lastelt
        _siftup_max(heap, 0)
        return returnitem
    return lastelt


def heapreplace_max[T: Ordered](heap: list[T], item: T, /) -> T:
    """Maxheap variant of heapreplace."""
    if len(heap) == 0:
        raise IndexError("index out of range")  # CPython's _heapq message
    returnitem = heap[0]
    heap[0] = item
    _siftup_max(heap, 0)
    return returnitem


def heappushpop_max[T: Ordered](heap: list[T], item: T, /) -> T:
    """Maxheap variant of heappushpop.

    The combined action runs more efficiently than heappush_max() followed by
    a separate call to heappop_max().
    """
    if heap and item < heap[0]:
        returnitem = heap[0]
        heap[0] = item
        _siftup_max(heap, 0)
        return returnitem
    return item


def heapify_max[T: Ordered](heap: list[T], /) -> None:
    """Maxheap variant of heapify."""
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


def _heappush_objects[T](heap: list[T], item: T, less: Callable[[T, T], bool]) -> None:
    heap.append(item)
    _siftdown_objects(heap, 0, len(heap) - 1, less)


def _heappop_objects[T](heap: list[T], less: Callable[[T, T], bool]) -> T:
    if len(heap) == 0:
        raise IndexError("index out of range")  # CPython's _heapq message
    lastelt = heap.pop()
    if heap:
        returnitem = heap[0]
        heap[0] = lastelt
        _siftup_objects(heap, 0, less)
        return returnitem
    return lastelt


def _heapreplace_objects[T](heap: list[T], item: T, less: Callable[[T, T], bool]) -> T:
    if len(heap) == 0:
        raise IndexError("index out of range")  # CPython's _heapq message
    returnitem = heap[0]
    heap[0] = item
    _siftup_objects(heap, 0, less)
    return returnitem


def _heappushpop_objects[T](heap: list[T], item: T, less: Callable[[T, T], bool]) -> T:
    if heap and less(heap[0], item):
        if len(heap) == 0:
            raise IndexError("index out of range")  # emptied by the comparison
        returnitem = heap[0]
        heap[0] = item
        _siftup_objects(heap, 0, less)
        return returnitem
    return item


def _heapify_objects[T](heap: list[T], less: Callable[[T, T], bool]) -> None:
    n = len(heap)
    for i in reversed(range(n // 2)):
        _siftup_objects(heap, i, less)


# The sifts of CPython's _heapq: two items change places at each step, so that a comparison that
# raises leaves every item in the heap, and one that changes the heap's length is an error.


def _siftdown_objects[T](heap: list[T], startpos: int, pos: int, less: Callable[[T, T], bool]) -> None:
    size = len(heap)
    if pos >= size:
        raise IndexError("index out of range")
    while pos > startpos:
        parentpos = (pos - 1) >> 1
        before = less(heap[pos], heap[parentpos])
        if len(heap) != size:
            raise RuntimeError("list changed size during iteration")
        if not before:
            break
        parent = heap[parentpos]
        heap[parentpos] = heap[pos]
        heap[pos] = parent
        pos = parentpos


def _siftup_objects[T](heap: list[T], pos: int, less: Callable[[T, T], bool]) -> None:
    endpos = len(heap)
    startpos = pos
    if pos >= endpos:
        raise IndexError("index out of range")
    while pos < endpos >> 1:
        childpos = 2 * pos + 1
        if childpos + 1 < endpos:
            if not less(heap[childpos], heap[childpos + 1]):
                childpos += 1
            if len(heap) != endpos:
                raise RuntimeError("list changed size during iteration")
        child = heap[childpos]
        heap[childpos] = heap[pos]
        heap[pos] = child
        pos = childpos
    _siftdown_objects(heap, startpos, pos, less)

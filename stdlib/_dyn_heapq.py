# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""heapq for dynamic code: lists of anything < compares, and key= (compiler/ocaml/src/syntax/twins.ml).

Adapted from CPython 3.14's Lib/heapq.py (original code by Kevin O'Connor, augmented by Tim Peters
and Raymond Hettinger). Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: merge() keeps its iterators' values in the heap's entries and takes the next with a default; the
sifts are the runtime's where the heap is a list of dynamic code.
"""

from typing import Any

from snakehead.pragma import cpp


@cpp("snakehead::dyn::heap_down", allocates="allocates")
def _heap_down(heap: Any, startpos: int, pos: int, most: bool, /) -> bool: ...


@cpp("snakehead::dyn::heap_up", allocates="allocates")
def _heap_up(heap: Any, pos: int, most: bool, /) -> bool: ...


def _no_list(what, x):
    return TypeError(f"{what} must be list, not {'None' if x is None else type(x).__name__}")


def heappush(heap, item, /):
    """Push item onto heap, maintaining the heap invariant."""
    if not isinstance(heap, list):
        raise _no_list("heappush() argument 1", heap)
    heap.append(item)
    _siftdown(heap, 0, len(heap)-1)


def heappop(heap, /):
    """Pop the smallest item off the heap, maintaining the heap invariant."""
    if not isinstance(heap, list):
        raise _no_list("heappop() argument", heap)
    if not heap:
        raise IndexError("index out of range")
    lastelt = heap.pop()    # raises appropriate IndexError if heap is empty
    if heap:
        returnitem = heap[0]
        heap[0] = lastelt
        _siftup(heap, 0)
        return returnitem
    return lastelt


def heapreplace(heap, item, /):
    """Pop and return the current smallest value, and add the new item.

    This is more efficient than heappop() followed by heappush(), and can be
    more appropriate when using a fixed-size heap.  Note that the value
    returned may be larger than item!  That constrains reasonable uses of
    this routine unless written as part of a conditional replacement:

        if item > heap[0]:
            item = heapreplace(heap, item)
    """
    if not isinstance(heap, list):
        raise _no_list("heapreplace() argument 1", heap)
    if not heap:
        raise IndexError("index out of range")
    returnitem = heap[0]    # raises appropriate IndexError if heap is empty
    heap[0] = item
    _siftup(heap, 0)
    return returnitem


def heappushpop(heap, item, /):
    """Fast version of a heappush followed by a heappop."""
    if not isinstance(heap, list):
        raise _no_list("heappushpop() argument 1", heap)
    if heap and heap[0] < item:
        if not heap:
            raise IndexError("index out of range")  # (emptied by the comparison)
        item, heap[0] = heap[0], item
        _siftup(heap, 0)
    return item


def heapify(x, /):
    """Transform list into a heap, in-place, in O(len(x)) time."""
    if not isinstance(x, list):
        raise _no_list("heapify() argument", x)
    n = len(x)
    # Transform bottom-up.  The largest index there's any point to looking at
    # is the largest with a child index in-range, so must have 2*i + 1 < n,
    # or i < (n-1)/2.  If n is even = 2*j, this is (2*j-1)/2 = j-1/2 so
    # j-1 is the largest, which is n//2 - 1.  If n is odd = 2*j+1, this is
    # (2*j+1-1)/2 = j so j-1 is the largest, and that's again n//2-1.
    for i in range(n // 2 - 1, -1, -1):
        _siftup(x, i)


# The sifts of CPython's _heapq: two items change places at each step, so that a comparison that
# raises leaves every item in the heap, and one that changes the heap's length is an error.


def _siftdown(heap, startpos, pos):
    if _heap_down(heap, startpos, pos, False):
        return
    size = len(heap)
    if pos >= size:
        raise IndexError("index out of range")
    while pos > startpos:
        parentpos = (pos - 1) >> 1
        before = heap[pos] < heap[parentpos]
        if len(heap) != size:
            raise RuntimeError("list changed size during iteration")
        if not before:
            break
        heap[parentpos], heap[pos] = heap[pos], heap[parentpos]
        pos = parentpos


def _siftup(heap, pos):
    if _heap_up(heap, pos, False):
        return
    endpos = len(heap)
    startpos = pos
    if pos >= endpos:
        raise IndexError("index out of range")
    while pos < endpos >> 1:
        # the smaller child (the larger, of a maxheap) goes up
        childpos = 2 * pos + 1
        if childpos + 1 < endpos:
            if not heap[childpos] < heap[childpos + 1]:
                childpos += 1
            if len(heap) != endpos:
                raise RuntimeError("list changed size during iteration")
        heap[childpos], heap[pos] = heap[pos], heap[childpos]
        pos = childpos
    _siftdown(heap, startpos, pos)


def nsmallest(n, iterable, key=None):
    """Find the n smallest elements in a dataset.

    Equivalent to:  sorted(iterable, key=key)[:n]
    """

    # Short-cut for n==1 is to use min()
    if n == 1:
        it = iter(iterable)
        sentinel = object()
        result = min(it, default=sentinel, key=key)
        return [] if result is sentinel else [result]

    # When n>=size, it's faster to use sorted()
    try:
        size = len(iterable)
    except (TypeError, AttributeError):
        pass
    else:
        if n >= size:
            return sorted(iterable, key=key)[:n]

    # When key is none, use simpler decoration
    if key is None:
        it = iter(iterable)
        # put the range(n) first so that zip() doesn't
        # consume one too many elements from the iterator
        result = [(elem, i) for i, elem in zip(range(n), it)]
        if not result:
            return result
        heapify_max(result)
        top = result[0][0]
        order = n
        _heapreplace = heapreplace_max
        for elem in it:
            if elem < top:
                _heapreplace(result, (elem, order))
                top, _order = result[0]
                order += 1
        result.sort()
        return [elem for (elem, order) in result]

    # General case, slowest method
    it = iter(iterable)
    result = [(key(elem), i, elem) for i, elem in zip(range(n), it)]
    if not result:
        return result
    heapify_max(result)
    top = result[0][0]
    order = n
    _heapreplace = heapreplace_max
    for elem in it:
        k = key(elem)
        if k < top:
            _heapreplace(result, (k, order, elem))
            top, _order, _elem = result[0]
            order += 1
    result.sort()
    return [elem for (k, order, elem) in result]


def nlargest(n, iterable, key=None):
    """Find the n largest elements in a dataset.

    Equivalent to:  sorted(iterable, key=key, reverse=True)[:n]
    """

    # Short-cut for n==1 is to use max()
    if n == 1:
        it = iter(iterable)
        sentinel = object()
        result = max(it, default=sentinel, key=key)
        return [] if result is sentinel else [result]

    # When n>=size, it's faster to use sorted()
    try:
        size = len(iterable)
    except (TypeError, AttributeError):
        pass
    else:
        if n >= size:
            return sorted(iterable, key=key, reverse=True)[:n]

    # When key is none, use simpler decoration
    if key is None:
        it = iter(iterable)
        result = [(elem, i) for i, elem in zip(range(0, -n, -1), it)]
        if not result:
            return result
        heapify(result)
        top = result[0][0]
        order = -n
        _heapreplace = heapreplace
        for elem in it:
            if top < elem:
                _heapreplace(result, (elem, order))
                top, _order = result[0]
                order -= 1
        result.sort(reverse=True)
        return [elem for (elem, order) in result]

    # General case, slowest method
    it = iter(iterable)
    result = [(key(elem), i, elem) for i, elem in zip(range(0, -n, -1), it)]
    if not result:
        return result
    heapify(result)
    top = result[0][0]
    order = -n
    _heapreplace = heapreplace
    for elem in it:
        k = key(elem)
        if top < k:
            _heapreplace(result, (k, order, elem))
            top, _order, _elem = result[0]
            order -= 1
    result.sort(reverse=True)
    return [elem for (k, order, elem) in result]

def heappop_max(heap, /):
    """Maxheap version of a heappop."""
    if not isinstance(heap, list):
        raise _no_list("heappop_max() argument", heap)
    if not heap:
        raise IndexError("index out of range")
    lastelt = heap.pop()    # raises appropriate IndexError if heap is empty
    if heap:
        returnitem = heap[0]
        heap[0] = lastelt
        _siftup_max(heap, 0)
        return returnitem
    return lastelt


def heapreplace_max(heap, item, /):
    """Maxheap version of a heappop followed by a heappush."""
    if not isinstance(heap, list):
        raise _no_list("heapreplace_max() argument 1", heap)
    if not heap:
        raise IndexError("index out of range")
    returnitem = heap[0]    # raises appropriate IndexError if heap is empty
    heap[0] = item
    _siftup_max(heap, 0)
    return returnitem


def heappush_max(heap, item, /):
    """Maxheap version of a heappush."""
    if not isinstance(heap, list):
        raise _no_list("heappush_max() argument 1", heap)
    heap.append(item)
    _siftdown_max(heap, 0, len(heap)-1)


def heappushpop_max(heap, item, /):
    """Maxheap fast version of a heappush followed by a heappop."""
    if not isinstance(heap, list):
        raise _no_list("heappushpop_max() argument 1", heap)
    if heap and item < heap[0]:
        if not heap:
            raise IndexError("index out of range")  # (emptied by the comparison)
        item, heap[0] = heap[0], item
        _siftup_max(heap, 0)
    return item


def heapify_max(x, /):
    """Transform list into a maxheap, in-place, in O(len(x)) time."""
    if not isinstance(x, list):
        raise _no_list("heapify_max() argument", x)
    n = len(x)
    for i in range(n // 2 - 1, -1, -1):
        _siftup_max(x, i)


def _siftdown_max(heap, startpos, pos):
    if _heap_down(heap, startpos, pos, True):
        return
    size = len(heap)
    if pos >= size:
        raise IndexError("index out of range")
    while pos > startpos:
        parentpos = (pos - 1) >> 1
        before = heap[parentpos] < heap[pos]
        if len(heap) != size:
            raise RuntimeError("list changed size during iteration")
        if not before:
            break
        heap[parentpos], heap[pos] = heap[pos], heap[parentpos]
        pos = parentpos


def _siftup_max(heap, pos):
    if _heap_up(heap, pos, True):
        return
    endpos = len(heap)
    startpos = pos
    if pos >= endpos:
        raise IndexError("index out of range")
    while pos < endpos >> 1:
        # the smaller child (the larger, of a maxheap) goes up
        childpos = 2 * pos + 1
        if childpos + 1 < endpos:
            if not heap[childpos + 1] < heap[childpos]:
                childpos += 1
            if len(heap) != endpos:
                raise RuntimeError("list changed size during iteration")
        heap[childpos], heap[pos] = heap[pos], heap[childpos]
        pos = childpos
    _siftdown_max(heap, startpos, pos)


_done = object()


def _entry_less(a, b, reverse):
    # (key, order, value, iterator): by the key, then by the order the iterables were given in
    if a[0] < b[0]:
        return not reverse
    if b[0] < a[0]:
        return reverse
    return a[1] < b[1]


def merge(*iterables, key=None, reverse=False):
    """Merge multiple sorted inputs into a single sorted output.

    Similar to sorted(itertools.chain(*iterables)) but returns a generator,
    does not pull the data into memory all at once, and assumes that each of
    the input streams is already sorted (smallest to largest).

    If *key* is not None, applies a key function to each element to determine
    its sort order.
    """
    heads = []
    for order, iterable in enumerate(iterables):
        it = iter(iterable)
        value = next(it, _done)
        if value is not _done:
            heads.append((value if key is None else key(value), order, value, it))
    while heads:
        best = 0
        for i in range(1, len(heads)):
            if _entry_less(heads[i], heads[best], reverse):
                best = i
        _, order, value, it = heads[best]
        yield value
        value = next(it, _done)
        if value is _done:
            del heads[best]
        else:
            heads[best] = (value if key is None else key(value), order, value, it)

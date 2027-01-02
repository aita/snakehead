# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""random for dynamic code: choice(), choices() and sample() of any value with a length and an item at each index, and triangular(),
which may give back an argument as it got it (compiler/ocaml/src/syntax/twins.ml), by the typed module's randrange() and random().

Adapted from CPython 3.14's Lib/random.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: dynamic code.
"""

import math
import random
from _dyn_bisect import bisect


def choice(seq):
    """Choose a random element from a non-empty sequence."""
    n = len(seq)
    if not n:
        raise IndexError("Cannot choose from an empty sequence")
    return seq[random.randrange(n)]


def sample(population, k, *, counts=None):
    """Chooses k unique random elements from a population sequence; *counts* says how many times each of them is there."""
    if isinstance(population, (dict, set, frozenset)) or not hasattr(population, "__getitem__"):
        raise TypeError("Population must be a sequence.  For dicts or sets, use sorted(d).")
    n = len(population)
    if counts is not None:
        cum_counts = []
        total = 0
        for count in counts:
            total += count
            cum_counts.append(total)
        if len(cum_counts) != n:
            raise ValueError("The number of counts does not match the population")
        total = cum_counts.pop() if cum_counts else 0
        if not isinstance(total, int):
            raise TypeError("Counts must be integers")
        if total < 0:
            raise ValueError("Counts must be non-negative")
        return [population[bisect(cum_counts, s)] for s in sample(range(total), k)]
    if not 0 <= k <= n:
        raise ValueError("Sample larger than population or is negative")
    result = [None] * k
    setsize = 21  # size of a small set minus size of an empty list
    if k > 5:
        setsize += 4 ** math.ceil(math.log(k * 3, 4))  # table size for big sets
    if n <= setsize:
        # An n-length list is smaller than a k-length set.
        # Invariant:  non-selected at pool[0 : n-i]
        pool = list(population)
        for i in range(k):
            j = random.randrange(n - i)
            result[i] = pool[j]
            pool[j] = pool[n - i - 1]  # move non-selected item into vacancy
    else:
        selected = set()
        for i in range(k):
            j = random.randrange(n)
            while j in selected:
                j = random.randrange(n)
            selected.add(j)
            result[i] = population[j]
    return result


def choices(population, weights=None, *, cum_weights=None, k=1):
    """Return a k sized list of population elements chosen with replacement.

    If the relative weights or cumulative weights are not specified,
    the selections are made with equal probability.
    """
    n = len(population)
    if cum_weights is None:
        if weights is None:
            n += 0.0  # convert to float for a small speed improvement
            return [population[math.floor(random.random() * n)] for i in range(k)]
        if isinstance(weights, int):
            raise TypeError(f"The number of choices must be a keyword argument: k={weights!r}")
        cum_weights = []
        total = None
        for w in weights:
            total = w if total is None else total + w
            cum_weights.append(total)
    elif weights is not None:
        raise TypeError("Cannot specify both weights and cumulative weights")
    if len(cum_weights) != n:
        raise ValueError("The number of weights does not match the population")
    total = cum_weights[-1] + 0.0  # convert to float
    if total <= 0.0:
        raise ValueError("Total of weights must be greater than zero")
    if not math.isfinite(total):
        raise ValueError("Total of weights must be finite")
    hi = n - 1
    return [population[bisect(cum_weights, random.random() * total, 0, hi)] for i in range(k)]


def triangular(low=0.0, high=1.0, mode=None):
    """Triangular distribution.

    Continuous distribution bounded by given lower and upper limits,
    and having a given mode value in-between.
    """
    u = random.random()
    try:
        c = 0.5 if mode is None else (mode - low) / (high - low)
    except ZeroDivisionError:
        return low
    if u > c:
        u = 1.0 - u
        c = 1.0 - c
        low, high = high, low
    return low + (high - low) * math.sqrt(u * c)

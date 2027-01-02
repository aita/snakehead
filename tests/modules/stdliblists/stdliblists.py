# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists of dynamic code given to the standard library's functions: they stay the caller's, to change afterwards."""

import bisect
import collections
import csv
import functools
import getopt
import heapq
import io
import itertools
import json
import math
import operator
import os.path
import posixpath
import random
import shlex
import statistics
import struct
import textwrap


def used(name, f, *lists):
    """f of the lists; then each is changed"""
    try:
        r = f(*lists)
        text = repr(r) if isinstance(r, (int, float, str, list, tuple, bool)) or r is None else type(r).__name__
    except Exception as e:
        text = type(e).__name__ + ": " + str(e)
    for xs in lists:
        try:
            xs.append(xs[0])
            xs.pop()
        except TypeError as e:
            text += " then " + str(e)
    print(name, text, lists)


def main():
    x = [1.0, 2.5, 3.0, 4.0, 4.0]
    y = [2.0, 4.0, 5.0, 4.0, 1.0]
    n = [3, 1, 2, 2]
    s = ["b", "a", "c"]
    used("covariance", statistics.covariance, x, y)
    used("covariance direct", lambda a, b: statistics.covariance(a, b), x, y)
    used("correlation of any type", statistics.correlation, x, y)
    used("correlation", lambda a, b: statistics.correlation(a, b), x, y)
    used("ranked", lambda a, b: statistics.correlation(a, b, method="ranked"), x, y)
    used("linear_regression", lambda a, b: statistics.linear_regression(a, b).slope, x, y)
    used("proportional", lambda a, b: statistics.linear_regression(a, b, proportional=True).slope, x, y)

    used("fmean one", lambda a: statistics.fmean(a), x)
    used("geometric_mean", lambda a: statistics.geometric_mean(a), x)
    used("mean", lambda a: statistics.mean(a), x)
    used("median", lambda a: statistics.median(a), x)

    used("median_grouped", lambda a: statistics.median_grouped(a), n)

    used("quantiles", lambda a: statistics.quantiles(a, n=4), x)
    used("stdev", lambda a: statistics.stdev(a), x)
    used("pstdev", lambda a: statistics.pstdev(a), x)
    used("variance", lambda a: statistics.variance(a), x)
    used("pvariance", lambda a: statistics.pvariance(a), x)
    used("fsum", lambda a: math.fsum(a), x)
    used("dist", lambda a, b: math.dist(a, b), x, y)
    used("hypot", lambda a: math.hypot(*a), x)
    used("gcd", lambda a: math.gcd(*a), n)
    used("bisect", lambda a: bisect.bisect(a, 3.0), x)
    used("bisect_left", lambda a: bisect.bisect_left(a, 3.0), x)
    used("insort", lambda a: bisect.insort(a, 3.5), x)
    used("heapify", lambda a: heapq.heapify(a), n)
    used("heappush", lambda a: heapq.heappush(a, 0), n)
    used("heappop", lambda a: heapq.heappop(a), n)
    used("nsmallest", lambda a: heapq.nsmallest(2, a), n)
    used("merge", lambda a, b: list(heapq.merge(a, b)), x, sorted(y))
    used("choice", lambda a: random.Random(1).choice(a), s)
    used("shuffle", lambda a: random.Random(1).shuffle(a), s)
    used("sample", lambda a: random.Random(1).sample(a, 2), s)
    used("choices", lambda a: random.Random(1).choices(a, k=3), s)
    used("choices weights", lambda a, b: random.Random(1).choices(a, b, k=3), s, [1, 2, 3])
    used("contains", lambda a: operator.contains(a, "a"), s)
    used("countOf", lambda a: operator.countOf(a, 2), n)
    used("indexOf", lambda a: operator.indexOf(a, 2), n)
    used("getopt", lambda a: getopt.getopt(a, "ab:"), ["-a", "-b", "1", "rest"])

    used("commonpath", lambda a: posixpath.commonpath(a), ["/usr/a", "/usr/b"])
    used("commonprefix", lambda a: os.path.commonprefix(a), ["abc", "abd"])
    used("shlex.join", lambda a: shlex.join(a), ["a b", "c"])
    used("Counter", lambda a: collections.Counter(a)[2], n)
    used("chain", lambda a, b: list(itertools.chain(a, b)), n, s)
    used("accumulate", lambda a: list(itertools.accumulate(a)), n)
    used("reduce", lambda a: functools.reduce(lambda p, q: p + q, a), n)
    used("str.join", lambda a: ",".join(a), s)
    used("json", lambda a: json.dumps(a), n)
    used("struct", lambda a: struct.pack("<4h", *a[:4]).hex(), n + n)
    used("fill", lambda a: textwrap.fill(" ".join(a), 3), s)
    out = io.StringIO()
    used("writerow", lambda a: csv.writer(out).writerow(a), s)
    used("reader", lambda a: list(csv.reader(a)), ["a,b", "c,d"])

    print(out.getvalue())


main()

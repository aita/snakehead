# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The library's functions of numbers and of what holds them, given ints, bools, tuples, ranges, sets and values whose type is known only when
the program runs, by python mode: CPython's results, values and types."""
import array
import bisect
import cmath
import collections
import colorsys
import datetime
import decimal
import fractions
import functools
import heapq
import itertools
import math
import operator
import random
import statistics
import struct
import unicodedata
from fractions import Fraction as F
from json import loads as J


def statistics_1():
    x = [1, 2, 3]
    y = [2, 4, 7]
    print(statistics.correlation(x, y))


def statistics_2():
    x = [1, 2, 3]
    y = [2, 4, 7]
    print(statistics.covariance(x, y))


def statistics_3():
    x = [1, 2, 3]
    y = [2, 4, 7]
    print(statistics.linear_regression(x, y))


def statistics_4():
    x = [1, 2, 3]
    w = [1, 1, 2]
    print(statistics.fmean(x, w))


def statistics_5():
    x = [1, 2, 3]
    w = [1, 1, 2]
    print(statistics.harmonic_mean(x, w))


def statistics_6():
    x = [1, 2, 3]
    print(statistics.mean(x), statistics.median(x))


def statistics_7():
    x = [1, 2, 3, 5]
    print(statistics.stdev(x), statistics.pvariance(x))


def statistics_8():
    x = [1, 2, 3, 5]
    print(statistics.quantiles(x))


def statistics_9():
    x = [1, 2, 3, 5]
    print(statistics.median_grouped(x), statistics.geometric_mean(x))


def statistics_10():
    x = (1, 2, 3)
    y = (2, 4, 7)
    print(statistics.correlation(x, y))


def statistics_11():
    x = range(3)
    print(statistics.correlation(x, range(1, 4)))


def statistics_12():
    x = [True, False, True]
    print(statistics.mean(x))


def math_1():
    p = [0, 0]
    q = [3, 4]
    print(math.dist(p, q))


def math_2():
    p = (0, 0)
    q = (3, 4)
    print(math.dist(p, q))


def math_3():
    x = [1, 2, 3]
    print(math.fsum(x), math.prod(x))


def math_4():
    x = [1, 2]
    y = [1.5, 2.5]
    print(math.sumprod(x, y))


def math_5():
    n = 2
    print(math.sqrt(n), math.pow(n, n), math.hypot(n, n))


def random_1():
    random.seed(1)
    w = [1, 2, 3]
    r = random.choices(['a', 'b', 'c'], w)
    print(len(r))


def random_2():
    random.seed(1)
    w = [1, 2, 3]
    r = random.choices(['a', 'b', 'c'], cum_weights=w, k=2)
    print(len(r))


def random_3():
    random.seed(1)
    w = (1, 2, 3)
    r = random.choices('abc', weights=w, k=2)
    print(len(r))


def random_4():
    random.seed(1)
    c = [1, 2]
    r = random.sample(['a', 'b'], 2, counts=c)
    print(len(r))


def random_5():
    random.seed(1)
    print(len(random.sample(range(10), 3)))


def random_6():
    random.seed(1)
    x = [1, 2, 3]
    random.shuffle(x)
    print(sorted(x))


def random_7():
    random.seed(1)
    n = 2
    print(random.uniform(n, n), random.triangular(n, n, n))


def heapq_1():
    a = [1, 4]
    b = [2.5, 3.5]
    print(list(heapq.merge(a, b)))


def heapq_2():
    a = [3, 1, 2]
    print(heapq.nlargest(2, a), heapq.nsmallest(2, (3, 1, 2)))


def bisect_1():
    a = [1, 2, 3]
    print(bisect.bisect_left(a, 2.5), bisect.bisect(a, 2))


def bisect_2():
    a = (1, 2, 3)
    print(bisect.bisect_left(a, 2))


def bisect_3():
    a = [1.5, 2.5]
    n = 2
    bisect.insort(a, n)
    print(a)


def itertools_1():
    a = [1, 2, 3]
    print(list(itertools.accumulate(a, initial=0)), list(itertools.pairwise((1, 2, 3))))


def functools_1():
    a = [1, 2, 3]
    print(functools.reduce(operator.add, a, 0))


def collections_1():
    x = [1, 2, 1]
    print(collections.Counter(x).most_common(1), collections.deque(x, 2))


def collections_2():
    d = collections.deque([1, 2])
    d.extend((3, 4))
    d.extendleft([0])
    print(d)


def collections_3():
    a = {'a': 1}
    b = {'b': 2}
    print(dict(collections.ChainMap(a, b)))


def struct_1():
    x = [1, 2]
    print(struct.pack('2i', *x), struct.unpack('i', bytearray(b'\x01\x00\x00\x00')))


def array_1():
    x = [1, 2]
    a = array.array('d', x)
    print(a)


def array_2():
    x = (1, 2)
    a = array.array('i', x)
    a.extend([3])
    print(a)


def fractions_1():
    n = 2
    print(fractions.Fraction(n, 4), fractions.Fraction(0.5))


def decimal_1():
    n = 2
    print(decimal.Decimal(n) + n, decimal.Decimal((0, (1, 2), -1)))


def datetime_1():
    n = 2
    print(datetime.timedelta(days=n, hours=1.5), datetime.timedelta(1) * n)


def datetime_2():
    n = 86400
    print(datetime.datetime.fromtimestamp(n, datetime.timezone.utc))


def colorsys_1():
    n = 1
    print(colorsys.rgb_to_hsv(n, 0, 0))


def cmath_1():
    n = 1
    print(cmath.sqrt(n), cmath.polar(n))


def operator_1():
    x = [1, 2]
    print(operator.itemgetter(0)(x), operator.concat([1], [2]))


def itertools_2():
    x = [1, 2]
    print(list(itertools.product(x, (3.5,))), list(itertools.zip_longest(x, ['a'], fillvalue=0)))


def unicodedata_1():
    print(unicodedata.normalize('NFC', 'é'), unicodedata.name('a'))


def statistics_13():
    print(statistics.correlation(J('[1,2,3]'), J('[2,4,7]')), statistics.correlation([1, 2, 3], J('[2,4,7]'), method='ranked'))


def statistics_14():
    print(statistics.correlation([1, 2, 3], [2, 4, 7]), statistics.covariance([1, 2, 3], [2, 4, 7]))


def statistics_15():
    print(statistics.covariance((1, 2, 3), range(3)), statistics.covariance([True, False, 2], [1, 2.5, 3]))


def statistics_16():
    print(statistics.linear_regression([1, 2, 3], [2, 4, 7]), statistics.linear_regression((1, 2, 3), (2, 4, 7), proportional=True))


def statistics_17():
    r = statistics.linear_regression(range(4), [3, 5, 7, 9])
    print(r.slope, r.intercept, r[0], tuple(r))
    a, b = r
    print(a, b)


def statistics_18():
    print(statistics.linear_regression([2 ** 60, 2 ** 60 + 1, 2 ** 60 + 5], [1, 2, 3], proportional=True), statistics.correlation([2 ** 53, 2 ** 53 + 1, 2 ** 53 + 2], [1, 2, 3], method='ranked'))


def statistics_19():
    print(statistics.correlation([1], [2]))


def statistics_20():
    print(statistics.correlation([1, 2], [2]))


def statistics_21():
    print(statistics.correlation([1, 1], [2, 3]))


def statistics_22():
    print(statistics.covariance([1, 2], [2]))


def statistics_23():
    print(statistics.linear_regression([1, 1], [2, 3]))


def statistics_24():
    print(statistics.correlation([1, 2], [2, 3], method='x'))


def statistics_25():
    print(statistics.covariance([F(1, 2), F(1, 3)], [1, 2]), statistics.correlation([F(1, 2), F(1, 3), 2], [1, 2, 5]))


def statistics_26():
    f = statistics.correlation
    print(f([1, 2, 3], [3, 2, 1]))


def statistics_27():
    print(statistics.fmean([1, 2, 3], [1, 1, 2]), statistics.fmean((1, 2, 3), weights=(1, 1, 2)), statistics.fmean(range(4)), statistics.fmean({1, 2}))


def statistics_28():
    print(statistics.harmonic_mean([40, 60], [5, 30]), statistics.harmonic_mean((40, 60), weights=(5, 30)), statistics.harmonic_mean([10]))


def statistics_29():
    print(statistics.mean({1, 3}), statistics.median((1, 2)), statistics.median((x for x in [3, 1, 2])), statistics.mode([1, True, 2]), statistics.multimode([1, 1, 2, 2]))


def statistics_30():
    print(statistics.pstdev([1, 2, 3, 6]), statistics.variance([1, 2, 3], 2), statistics.pvariance([1, 2, 3], mu=2), statistics.quantiles([1, 2, 3, 4], n=3, method='inclusive'))


def statistics_31():
    d = statistics.NormalDist(1, 2)
    print(d, d.mean, d.stdev, d.variance, d.cdf(1), d.pdf(0), d.inv_cdf(0.5), d.zscore(3), d.quantiles(2))


def statistics_32():
    d = statistics.NormalDist.from_samples([1, 2, 3, 6])
    print(d, d.median, d.mode, d + 1, d * 2, d - statistics.NormalDist(1, 1))


def statistics_33():
    d = statistics.NormalDist.from_samples(J('[1, 2, 3, 6]'))
    print(d, d.overlap(statistics.NormalDist(J('1'), J('2'))))


def statistics_34():
    d = statistics.NormalDist.from_samples((1, 2, 3))
    print(d)
    print(statistics.NormalDist.from_samples(range(5)))


def math_6():
    print(math.fsum([1, 2]), math.fsum((1, 2)), math.fsum({1, 2}), math.fsum(range(4)), math.fsum((x for x in [1, 2])), math.fsum({1: 2}))


def math_7():
    print(math.fsum(J('[1, 2.5]')), math.dist(J('[1, 2]'), (4, 6)), math.dist(range(2), [3, 5]), math.hypot(*J('[3, 4]')))


def math_8():
    print(math.prod([1, 2, 3]), math.prod((1, 2.5)), math.prod([], start=2), math.prod(range(1, 4)), math.prod([True, 2]))


def math_9():
    print(math.sumprod([1, 2], [3, 4]), math.sumprod((1, 2), (3, 4.5)), math.sumprod(range(3), range(3)), math.gcd(*[4, 6]), math.lcm(4, 6))


def math_10():
    print(math.dist([1], [1, 2]))


def random_8():
    r = random.Random(1)
    print(r.choices(['a', 'b'], [1, 3], k=3), r.choices('ab', (1, 3), k=3), r.choices([1, 2], cum_weights=(1, 4), k=3), r.choices(range(4), weights=range(1, 5)))


def random_9():
    random.seed(2)
    print(random.choices(J('[1, 2, 3]'), J('[1, 2, 3]'), k=4), random.choices((1, 2), cum_weights=J('[1, 2]')), random.sample(J('[1, 2, 3]'), 2), random.choice(J('[1, 2]')))


def random_10():
    random.seed(3)
    x = [1, 'a', 2.5, None]
    random.shuffle(x)
    print(x, random.sample(x, 2), random.choice(x), random.choice((1, 2)), random.choice('abc'), random.choice(range(9)))


def random_11():
    r = random.Random(3)
    x = [1, 2, 3, 4]
    r.shuffle(x)
    print(x, r.sample(x, 2), r.choice(x), r.sample(range(100), 3), r.sample((1, 2, 3), 2), r.choice((1, 2)))


def random_12():
    r = random.Random(3)
    x = J('[1, 2, 3, 4]')
    r.shuffle(x)
    print(x, r.sample(x, 2), r.choice(x))


def random_13():
    random.seed(5)
    print(random.gauss(0, 1), random.normalvariate(0, 1), random.expovariate(2), random.betavariate(1, 2), random.gammavariate(2, 1), random.paretovariate(2), random.weibullvariate(1, 2), random.vonmisesvariate(0, 1), random.lognormvariate(0, 1))


def random_14():
    random.seed(5)
    print(random.randint(1, 5), random.randrange(3), random.randrange(1, 9, 2), random.getrandbits(5), random.binomialvariate(10, 0.5), random.randint(True, 3))


def struct_2():
    print(struct.pack('2i', *(1, 2)), struct.pack('d', 1), struct.pack('f', True), struct.pack('?', 1), struct.calcsize('id'), struct.unpack_from('i', b'\x01\x00\x00\x00'))


def array_3():
    print(array.array('d', (1, 2)), array.array('d', range(2)), array.array('i', [True, 2]), array.array('b', b'ab'))
    a = array.array('d')
    a.append(1)
    a.extend((2, 3))
    a.fromlist([4])
    a[0] = 7
    a.insert(0, 8)
    print(a, a.count(4), a.index(4))


def array_4():
    a = array.array('d', J('[1, 2.5]'))
    a.extend(J('[3]'))
    print(a, a.tolist(), 1 in a)


def heapq_3():
    h = [3, 1.5, 2]
    heapq.heapify(h)
    heapq.heappush(h, 1)
    print(heapq.heappop(h), heapq.heappushpop(h, 0), heapq.heapreplace(h, 9), h, heapq.nlargest(2, {3, 1}), heapq.nsmallest(2, range(5)), list(heapq.merge((1, 4), [2.5], range(2))))


def bisect_4():
    a = [1, 2, 3.5]
    bisect.insort(a, True)
    bisect.insort_left(a, 2.5)
    print(a, bisect.bisect((1, 2), 1.5), bisect.bisect_right(range(9), 4), bisect.bisect_left([1, 2], 2, key=lambda x: x))


def datetime_3():
    d = datetime.timedelta
    print(d(1, 2, 3), d(days=1.5), d(hours=True), d(2) / 4, d(2) / 0.5, d(2) * 1.5, d(5) // 2, d(5) / d(2), d(1).total_seconds(), datetime.datetime.fromtimestamp(1.5, datetime.timezone.utc), datetime.timezone(d(hours=1)))


def datetime_4():
    n = J('2')
    print(datetime.timedelta(n), datetime.timedelta(n) * n, datetime.timedelta(seconds=J('1.5')), datetime.date(2024, n, n), datetime.datetime.fromtimestamp(n, datetime.timezone.utc))


def decimal_2():
    D = decimal.Decimal
    print(D(1) + 1, D(True), D(1.5), D((1, (1, 2), -1)), D(7).quantize(D(1)), D(2) ** 3, 2 ** D(2), D(1) == 1, D.from_float(2), D(1).compare(2), decimal.Context(prec=3).divide(1, 3))


def cmath_2():
    print(cmath.phase(1), cmath.rect(1, 0), cmath.exp(0), cmath.isclose(1, 1), cmath.polar(3 + 4j), cmath.sqrt(-1), cmath.log(1, 2))


def colorsys_2():
    print(colorsys.rgb_to_hls(1, 0, 0), colorsys.hls_to_rgb(0, 1, 0), colorsys.rgb_to_yiq(1, 1, 1))


def itertools_3():
    print(list(itertools.chain([1], (2.5,), {'a'})), list(itertools.chain.from_iterable([[1], (2,)])), list(itertools.combinations((1, 2, 3), 2)), list(itertools.permutations(range(3), 2)), list(itertools.product([1], repeat=2)), list(itertools.batched((1, 2, 3), 2)))


def itertools_4():
    print(list(itertools.accumulate((1, 2.5, 3))), list(itertools.accumulate([True, 2])), list(itertools.repeat(1, 2)), list(itertools.compress((1, 2), (0, 1))), list(itertools.islice(itertools.count(1, 0.5), 3)), list(itertools.zip_longest([1], (), fillvalue=0)), list(itertools.combinations_with_replacement([1, 2], 2)))


def collections_4():
    c = collections.Counter({'a': 1, 'b': 2.5})
    c.update(a=1)
    c.subtract(['a'])
    print(c, c.total(), collections.Counter((1, True)), collections.deque((1, 2), maxlen=1), collections.OrderedDict([(1, 2)]), collections.ChainMap({1: 2}, {3: 4.5})[3])


def functools_2():
    print(functools.reduce(operator.add, (1, 2.5)), functools.reduce(operator.mul, [1, 2], 0.5), functools.reduce(lambda a, b: a + b, range(4)), operator.add(1, True), operator.countOf([1, 1.0], 1), operator.contains((1, 2), 1))


def unicodedata_2():
    print(unicodedata.numeric('5'), unicodedata.numeric('x', 1), unicodedata.decimal('5'), unicodedata.digit('x', 2.5))


def attempt(f):
    print("--", f.__name__)
    try:
        f()
    except Exception as e:
        print(type(e).__name__, e)


for f in [statistics_1, statistics_2, statistics_3, statistics_4, statistics_5, statistics_6, statistics_7,
          statistics_8, statistics_9, statistics_10, statistics_11, statistics_12, math_1, math_2, math_3, math_4,
          math_5, random_1, random_2, random_3, random_4, random_5, random_6, random_7, heapq_1, heapq_2, bisect_1,
          bisect_2, bisect_3, itertools_1, functools_1, collections_1, collections_2, collections_3, struct_1,
          array_1, array_2, fractions_1, decimal_1, datetime_1, datetime_2, colorsys_1, cmath_1, operator_1,
          itertools_2, unicodedata_1, statistics_13, statistics_14, statistics_15, statistics_16, statistics_17,
          statistics_18, statistics_19, statistics_20, statistics_21, statistics_22, statistics_23, statistics_24,
          statistics_25, statistics_26, statistics_27, statistics_28, statistics_29, statistics_30, statistics_31,
          statistics_32, statistics_33, statistics_34, math_6, math_7, math_8, math_9, math_10, random_8, random_9,
          random_10, random_11, random_12, random_13, random_14, struct_2, array_3, array_4, heapq_3, bisect_4,
          datetime_3, datetime_4, decimal_2, cmath_2, colorsys_2, itertools_3, itertools_4, collections_4,
          functools_2, unicodedata_2]:
    attempt(f)

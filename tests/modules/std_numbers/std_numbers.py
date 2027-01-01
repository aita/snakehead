# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The functions of the library that take a float, given an int, a bool, a float and a large int by dynamic code: what CPython gives, value and type."""
import cmath
import colorsys
import configparser
import fractions
import math
import queue
import random
import socket
import statistics
import subprocess
import threading
import time
import unicodedata

VALUES = [0, 1, True, 2, 0.5, 10**20, -3]


def show(x):
    if isinstance(x, (tuple, list)):
        return "(" + " ".join(show(y) for y in x) + ")"
    if isinstance(x, float):
        return f"float {x:.10g}"
    return f"{type(x).__name__} {x}"


def attempt(name, f, *args):
    try:
        print(name, args, show(f(*args)))
    except (ValueError, OverflowError, TypeError, ZeroDivisionError) as e:
        print(name, args, type(e).__name__, e)


def one_number():
    for f in [math.sqrt, math.cbrt, math.exp, math.exp2, math.expm1, math.log, math.log2, math.log10, math.log1p, math.sin, math.cos,
             math.tan, math.asin, math.acos, math.atan, math.sinh, math.cosh, math.tanh, math.asinh, math.acosh, math.atanh, math.degrees,
             math.radians, math.erf, math.erfc, math.gamma, math.lgamma, math.floor, math.ceil, math.trunc, math.fabs, math.frexp,
             math.modf, math.ulp, math.isnan, math.isinf, math.isfinite]:
        name = f.__name__
        for v in VALUES:
            if name in ("cosh", "sinh", "exp", "exp2", "expm1", "gamma", "lgamma") and v == 10**20:
                continue
            attempt(name, f, v)


def two_numbers():
    for f in [math.pow, math.atan2, math.copysign, math.fmod, math.remainder, math.nextafter, math.isclose, math.hypot, math.log]:
        name = f.__name__
        for a, b in ((1, 2), (True, 3), (2.5, 2), (7, 0.5), (3, 4.0), (0, 1)):
            attempt(name, f, a, b)
    attempt("fma", math.fma, 2, 3, True)
    attempt("ldexp", math.ldexp, 3, 2)
    attempt("dist", math.dist, [1, 2], (4, 6.0))
    attempt("hypot", math.hypot, 3, 4, 12)
    attempt("fsum", math.fsum, [1, 2.5, True])
    attempt("isclose", lambda a, b: math.isclose(a, b, rel_tol=1, abs_tol=0), 1, 2)
    attempt("rect", cmath.rect, 1, 0)
    attempt("cisclose", lambda a, b: cmath.isclose(a, b, rel_tol=1, abs_tol=0), 1, 2)


def colours():
    for f in (colorsys.rgb_to_yiq, colorsys.yiq_to_rgb, colorsys.rgb_to_hls, colorsys.hls_to_rgb, colorsys.rgb_to_hsv, colorsys.hsv_to_rgb):
        for args in ((1, 0, 0), (0, 0, 0), (1, 1, 1), (0.5, 1, 0), (True, False, 0.25), (0, 1, 1)):
            attempt(f.__name__, f, *args)


def randoms():
    random.seed(7)
    r = random.Random(3)
    attempt("uniform", random.uniform, 1, 3)
    attempt("Random.uniform", r.uniform, 1, 3)
    attempt("uniform", random.uniform, 2, 2)
    attempt("Random.uniform", r.uniform, 2, 2)
    attempt("triangular", random.triangular, 1, 1, 1)
    attempt("Random.triangular", r.triangular, 1, 1, 1)
    attempt("triangular", random.triangular, 0, 10)
    attempt("Random.triangular", r.triangular, 0, 10)
    attempt("triangular", random.triangular, 0, 10, 5)
    attempt("Random.triangular", r.triangular, 0, 10, 5)
    attempt("normalvariate", random.normalvariate, 0, 1)
    attempt("Random.normalvariate", r.normalvariate, 0, 1)
    attempt("normalvariate", random.normalvariate, 5, 0)
    attempt("Random.normalvariate", r.normalvariate, 5, 0)
    attempt("gauss", random.gauss, 1, 2)
    attempt("Random.gauss", r.gauss, 1, 2)
    attempt("lognormvariate", random.lognormvariate, 0, 1)
    attempt("Random.lognormvariate", r.lognormvariate, 0, 1)
    attempt("expovariate", random.expovariate, 2)
    attempt("Random.expovariate", r.expovariate, 2)
    attempt("vonmisesvariate", random.vonmisesvariate, 0, 4)
    attempt("Random.vonmisesvariate", r.vonmisesvariate, 0, 4)
    attempt("gammavariate", random.gammavariate, 1, 2)
    attempt("Random.gammavariate", r.gammavariate, 1, 2)
    attempt("gammavariate", random.gammavariate, 3, 1)
    attempt("Random.gammavariate", r.gammavariate, 3, 1)
    attempt("betavariate", random.betavariate, 1, 2)
    attempt("Random.betavariate", r.betavariate, 1, 2)
    attempt("paretovariate", random.paretovariate, 3)
    attempt("Random.paretovariate", r.paretovariate, 3)
    attempt("weibullvariate", random.weibullvariate, 1, 2)
    attempt("Random.weibullvariate", r.weibullvariate, 1, 2)
    attempt("binomialvariate", random.binomialvariate, 10, 1)
    attempt("Random.binomialvariate", r.binomialvariate, 10, 1)
    attempt("binomialvariate", random.binomialvariate, 5, 0)
    attempt("Random.binomialvariate", r.binomialvariate, 5, 0)
    attempt("choices", random.choices, [1, 2, 3], [1, 0, 2])
    attempt("Random.choices", r.choices, [1, 2, 3], [1, 0, 2])


def statistic():
    for data in ([1, 2, 3, 4], [1, 2.5, 3], [True, 2, 3], [2, 2, 2], [1.5]):
        for f in [statistics.mean, statistics.fmean, statistics.median, statistics.median_low, statistics.median_grouped,
                 statistics.geometric_mean, statistics.harmonic_mean, statistics.variance, statistics.pvariance, statistics.stdev,
                 statistics.pstdev, statistics.mode]:
            attempt(f.__name__, f, data)
    attempt("quantiles", statistics.quantiles, [1, 2, 3, 4, 5])
    attempt("covariance", statistics.covariance, [1, 2, 3], [1, 5, 7])
    attempt("correlation", statistics.correlation, [1, 2, 3], [1, 5, 7])
    attempt("regression", statistics.linear_regression, [1, 2, 3], [1, 5, 7])
    attempt("variance", statistics.variance, [1, 2, 3], 2)
    attempt("fmean", statistics.fmean, [1, 2], [3, 1])
    d = statistics.NormalDist(1, 2)
    print(d, d.mean, d.stdev, d.variance, d + 1, 2 - d, d * 3, d / 2, d == statistics.NormalDist(1.0, 2.0))
    attempt("pdf", d.pdf, 1)
    attempt("cdf", d.cdf, 1)
    attempt("zscore", d.zscore, 1)
    attempt("inv_cdf", d.inv_cdf, 0.5)


def others():
    h = fractions.Fraction(1, 2)
    for v in VALUES:
        attempt("Fraction", lambda x: (h + x, h * x, x - h, h > x), v)
    c = configparser.ConfigParser()
    c.read_string("[a]\nx = 1\n")
    for v in (None, 3, True, 2.5, "s", [1]):
        attempt("getfloat", lambda v: c.getfloat("a", "y", fallback=v), v)
        attempt("section", lambda v: c["a"].getfloat("y", fallback=v), v)
    attempt("getfloat", lambda v: c.getfloat("a", "x", fallback=v), 3)
    for v in (None, 3, True, 2.5, "s"):
        attempt("numeric", lambda v: unicodedata.numeric("a", v), v)
    for v in (1, 0.5):
        e = subprocess.TimeoutExpired("cmd", v)
        print(show(e.timeout), e)


def waits():
    """Every timeout as an int, a bool and a float; a wrong one is refused with CPython's words"""
    lock, held = threading.Lock(), threading.RLock()
    lock.acquire()
    for v in (0, False, 0.0, 0.01):
        attempt("Lock", lambda t: lock.acquire(timeout=t), v)
        attempt("RLock", lambda t: held.acquire(timeout=t), v)
        attempt("Event", threading.Event().wait, v)
        condition = threading.Condition()
        with condition:
            attempt("Condition", condition.wait, v)
            attempt("wait_for", lambda t: condition.wait_for(lambda: False, t), v)
        thread = threading.Thread(target=time.sleep, args=(v,))
        thread.start()
        attempt("sleep", time.sleep, v)
        thread.join(5)
        attempt("join", thread.join, v)
        for q in (queue.Queue(1), queue.LifoQueue(1), queue.SimpleQueue()):
            try:
                q.get(timeout=v)
            except queue.Empty:
                print("Empty", v)
            q.put(v, timeout=v)
            print(show(q.get(True, 1)))
        full = queue.Queue(1)
        full.put(1)
        try:
            full.put(2, True, v)
        except queue.Full:
            print("Full", v)
        a, b = socket.socketpair()
        with a, b:
            a.settimeout(v)
            print(show(a.gettimeout()), a.timeout, a.getblocking())
            try:
                a.recv(1)
            except (BlockingIOError, TimeoutError) as e:
                print(type(e).__name__)
            b.sendall(b"x")
            a.settimeout(5)
            print(a.recv(1))
    attempt("Lock", lambda t: lock.acquire(timeout=t), -2)
    attempt("Lock", lambda t: lock.acquire(False, t), 1)
    attempt("sleep", time.sleep, -1)
    socket.setdefaulttimeout(3)
    print(show(socket.getdefaulttimeout()))
    socket.setdefaulttimeout(None)


one_number()
two_numbers()
colours()
randoms()
statistic()
others()
waits()

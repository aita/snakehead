# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""Random variable generators.

    bytes
    -----
           uniform bytes (values between 0 and 255)

    integers
    --------
           uniform within range

    sequences
    ---------
           pick random element
           pick random sample
           pick weighted random sample
           generate random permutation

    distributions on the real line:
    ------------------------------
           uniform
           triangular
           normal (Gaussian)
           lognormal
           negative exponential
           gamma
           beta
           pareto
           Weibull

    distributions on the circle (angles 0 to 2pi)
    ---------------------------------------------
           circular uniform
           von Mises

    discrete distributions
    ----------------------
           binomial

Snakehead: typed, over the runtime's Mersenne Twister (the same sequences as CPython's for the same
int seed).  seed() takes an int of up to 64 bits or nothing; choice(), sample() and choices() take
a list or a str (sample() a range's start and stop through randrange()); no getstate()/setstate(),
SystemRandom; counts= of sample() is not there yet.  With an int of a fixed size (--int 64, 32)
getrandbits(k) raises an OverflowError for more bits than an int holds without its sign.

This is CPython 3.14's Lib/random.py, with getrandbits() and the Mersenne Twister of
Modules/_randommodule.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: typed; the module's functions call a hidden generator object; a generator of its own
(Random) keeps its state in a list; choice(), sample() and choices() of a list or a str.
"""

from __future__ import annotations

import math as _math
import sys as _sys
from collections.abc import Iterable
from typing import Any, Final, overload

from snakehead.pragma import cpp
from snakehead.types import i64, narrow, u32, u64

__all__ = ["Random", "betavariate", "binomialvariate", "choice", "choices", "expovariate", "gammavariate", "gauss",
           "getrandbits", "lognormvariate", "normalvariate", "paretovariate", "randbytes",
           "randint", "random", "randrange", "sample", "seed", "shuffle", "triangular",
           "uniform", "vonmisesvariate", "weibullvariate", "_snk_choice_of_range", "_snk_choices_of_range"]

_BPF: Final = 53  # Number of bits in a float
_FIXED: Final = _sys.maxsize + 1 < 0  # whether an int has a fixed size
_INT_BITS: Final = _sys.maxsize.bit_length()
_RECIP_BPF: Final = 1.0 / 9007199254740992.0  # 2 ** -_BPF


@cpp("snakehead::random::seed", raises=False, allocates="makes big ints of a seed past the small ints")
def _seed(n: int, /) -> None: ...


@cpp("snakehead::random::random", raises=False, allocates=None)
def random() -> float:
    """random() -> x in the interval [0, 1)."""
    ...


@cpp("snakehead::random::word", raises=False, allocates=None)
def _word() -> int: ...


@cpp("snakehead::random::entropy", raises=False, allocates=None)
def _entropy() -> int:
    """a seed for seed() without one: no two calls give the same"""
    ...


def _range_length(start: int, stop: int, step: int) -> int:
    if step == 0:
        raise ValueError("range() arg 3 must not be zero")
    n = (stop - start + step - 1) // step if step > 0 else (start - stop - step - 1) // -step
    return n if n > 0 else 0


def _float(x: int | float) -> float:
    return x if isinstance(x, float) else float(x)


class Random:
    """Random number generator base class used by bound module functions."""

    def __init__(self, x: int | None = None) -> None:
        self._state: list[u32] = []
        self._index = 625
        self.gauss_next: Any = None  # (a float or None; an Any, which vars() reads)
        self._start(x)

    def _start(self, x: int | None) -> None:
        self.seed(x)

    def seed(self, a: int | None = None) -> None:
        """Initialize internal state from a seed."""
        n = _entropy() if a is None else abs(a)
        key: list[u32] = []
        while True:
            key.append(u32(n))
            n >>= 32
            if n == 0 or n == -1:  # (-1: of the most negative int of a fixed size, whose abs() it is)
                break
        self._init_by_array(key)
        self.gauss_next = None

    def _init_by_array(self, key: list[u32]) -> None:
        mt = [u32(19650218)]
        for i in range(1, 624):
            prev = mt[i - 1]
            mt.append((prev ^ (prev >> 30)) * 1812433253 + i)
        i = 1
        j = 0
        for k in range(max(624, len(key))):
            prev = mt[i - 1]
            mt[i] = (mt[i] ^ ((prev ^ (prev >> 30)) * 1664525)) + key[j] + j
            i += 1
            j += 1
            if i >= 624:
                mt[0] = mt[623]
                i = 1
            if j >= len(key):
                j = 0
        for k in range(623):
            prev = mt[i - 1]
            mt[i] = (mt[i] ^ ((prev ^ (prev >> 30)) * 1566083941)) - i
            i += 1
            if i >= 624:
                mt[0] = mt[623]
                i = 1
        mt[0] = u32(0x80000000)
        self._state = mt
        self._index = 624

    def _next(self) -> u32:
        mt = self._state
        i = self._index  # (read once: another thread may draw from the same generator)
        if i >= 624:
            for k in range(624):
                y = (mt[k] & u32(0x80000000)) | (mt[(k + 1) % 624] & 0x7FFFFFFF)
                mt[k] = mt[(k + 397) % 624] ^ (y >> 1) ^ (u32(0x9908B0DF) if y & 1 else u32(0))
            i = 0
        y = mt[i]
        self._index = i + 1
        y ^= y >> 11
        y ^= (y << 7) & u32(0x9D2C5680)
        y ^= (y << 15) & u32(0xEFC60000)
        y ^= y >> 18
        return y

    def random(self) -> float:
        """random() -> x in the interval [0, 1)."""
        a = float(self._next() >> 5)
        b = float(self._next() >> 6)
        return (a * 67108864.0 + b) * _RECIP_BPF

    def getrandbits(self, k: int) -> int:
        """getrandbits(k) -> x.  Generates an int with k random bits."""
        # (an int of a fixed size: as many bits as it holds, whatever the draw)
        if k > _INT_BITS and _FIXED:
            raise OverflowError(f"getrandbits({k}): an int holds {_INT_BITS} random bits")
        if k < 0:
            raise ValueError("Cannot convert negative int")
        if k == 0:
            return 0
        if k <= 32:
            return int(self._next() >> (32 - k))
        if not _FIXED:
            return int.from_bytes(self._bytes_of_bits(k), "little")
        result = 0
        shift = 0
        while k > 0:
            r = self._next()
            if k < 32:
                r >>= 32 - k
            result |= int(r) << shift
            shift += 32
            k -= 32
        return result

    def randbytes(self, n: int) -> bytes:
        """Generate n random bytes."""
        if n < 0:
            raise ValueError("negative argument not allowed")
        if _FIXED:
            return self._bytes_of_bits(n * 8)
        return self.getrandbits(n * 8).to_bytes(n, "little")

    def _bytes_of_bits(self, k: int) -> bytes:
        """The bytes of k random bits, the least significant first, drawn a word at a time."""
        out = bytearray((k + 7) // 8)
        at = 0
        while k > 0:
            r = self._next()
            if k < 32:
                r >>= 32 - k
            for i in range(at, min(at + 4, len(out))):
                out[i] = int(r & 255)
                r >>= 8
            at += 4
            k -= 32
        return bytes(out)

    def _step_below(self, start: int, last: u64, step: u64) -> int:
        """start + step * r, r a random int in the range [0, last]: _randbelow(last + 1), where last + 1 is
        past an int of a fixed size.  The sum is taken modulo 2**64, and is in the range asked for."""
        k = 0
        n = last + 1
        if n == 0:
            k = 65
        while n != 0:
            n >>= 1
            k += 1
        while True:
            r = u64(0)
            fits = True
            for i in range(0, k, 32):
                w = u64(self._next())
                if k - i < 32:
                    w >>= 32 - (k - i)
                if i < 64:
                    r |= w << i
                elif w != 0:
                    fits = False
            if fits and r <= last:
                return int(i64(u64(start) + r * step))

    def _randbelow(self, n: int) -> int:
        """Return a random int in the range [0,n).  Defined for n > 0."""
        k = n.bit_length()
        r = self.getrandbits(k)  # 0 <= r < 2**k
        while r >= n:
            r = self.getrandbits(k)
        return r

    # -------------------- integer methods  -------------------

    def randrange(self, start: int, stop: int | None = None, step: int = 1) -> int:
        """Choose a random item from range(stop) or range(start, stop[, step])."""
        if stop is None:
            if step != 1:
                raise TypeError("Missing a non-None stop argument")
            if start > 0:
                return self._randbelow(start)
            raise ValueError("empty range for randrange()")
        width = stop - start
        if (width > 0) != (stop > start) or (step > 1 and width > 0 and width + step - 1 < 0) or (step < 0 and width < 0 and width + step + 1 > 0):
            # (past an int of a fixed size)
            if step > 0 and stop > start:
                return self._step_below(start, (u64(stop) - u64(start) - 1) // u64(step), u64(step))
            if step < 0 and stop < start:
                return self._step_below(start, (u64(start) - u64(stop) - 1) // (u64(0) - u64(step)), u64(step))
        if step == 1:
            if width > 0:
                return start + self._randbelow(width)
            raise ValueError(f"empty range in randrange({start}, {stop})")
        if step > 0:
            n = (width + step - 1) // step
        elif step < 0:
            n = (width + step + 1) // step
        else:
            raise ValueError("zero step for randrange()")
        if n <= 0:
            raise ValueError(f"empty range in randrange({start}, {stop}, {step})")
        return start + step * self._randbelow(n)

    def randint(self, a: int, b: int) -> int:
        """Return random integer in range [a, b], including both end points."""
        if b < a:
            raise ValueError(f"empty range in randint({a}, {b})")
        n = b - a + 1
        if n <= 0:  # (past an int of a fixed size)
            return self._step_below(a, u64(b) - u64(a), u64(1))
        return a + self._randbelow(n)

    # -------------------- sequence methods  -------------------

    def _index_below(self, n: int) -> int:
        if not n:
            raise IndexError("Cannot choose from an empty sequence")
        return self._randbelow(n)

    def _sample_indices(self, n: int, k: int) -> list[int]:
        if not 0 <= k <= n:
            raise ValueError("Sample larger than population or is negative")
        result: list[int] = []
        setsize = 21  # size of a small set minus size of an empty list
        if k > 5:
            setsize += 4 ** _math.ceil(_math.log(k * 3, 4))  # table size for big sets
        if n <= setsize:
            pool = list(range(n))
            for i in range(k):
                j = self._randbelow(n - i)
                result.append(pool[j])
                pool[j] = pool[n - i - 1]  # move non-selected item into vacancy
        else:
            selected: set[int] = set()
            for i in range(k):
                j = self._randbelow(n)
                while j in selected:
                    j = self._randbelow(n)
                selected.add(j)
                result.append(j)
        return result

    def _weighted(self, n: int, weights: list[float] | None, cum_weights: list[float] | None,
                  k: int) -> list[int]:
        if cum_weights is None:
            if weights is None:
                fn = float(n)
                return [_math.floor(self.random() * fn) for i in range(k)]
            cum: list[float] = []
            total = 0.0
            for w in weights:
                total += w
                cum.append(total)
        elif weights is not None:
            raise TypeError("Cannot specify both weights and cumulative weights")
        else:
            cum = cum_weights
        if len(cum) != n:
            raise ValueError("The number of weights does not match the population")
        total = cum[-1] + 0.0
        if total <= 0.0:
            raise ValueError("Total of weights must be greater than zero")
        if not _math.isfinite(total):
            raise ValueError("Total of weights must be finite")
        hi = n - 1
        out: list[int] = []
        for i in range(k):
            x = self.random() * total
            lo = 0
            top = hi
            while lo < top:
                mid = (lo + top) // 2
                if x < cum[mid]:
                    top = mid
                else:
                    lo = mid + 1
            out.append(lo)
        return out

    def choice[T](self, seq: list[T]) -> T:
        """Choose a random element from a non-empty sequence."""
        return seq[self._index_below(len(seq))]

    def shuffle[T](self, x: list[T]) -> None:
        """Shuffle list x in place, and return None."""
        for i in range(len(x) - 1, 0, -1):
            # pick an element in x[:i+1] with which to exchange x[i]
            j = self._randbelow(i + 1)
            x[i], x[j] = x[j], x[i]

    def sample[T](self, population: Iterable[T], k: int) -> list[T]:
        """Chooses k unique random elements from a population sequence."""
        pool = list(population)
        return [pool[j] for j in self._sample_indices(len(pool), k)]

    def choices[T](self, population: list[T], weights: Iterable[float] | None = None, *,
                   cum_weights: Iterable[float] | None = None, k: int = 1) -> list[T]:
        """Return a k sized list of population elements chosen with replacement."""
        w = None if weights is None else list(weights)
        c = None if cum_weights is None else list(cum_weights)
        return [population[j] for j in self._weighted(len(population), w, c, k)]

    # (choice() and choices() of a range(...), whose items no list holds)
    def _choice_of_range(self, start: int, stop: int, step: int) -> int:
        return start + step * self._index_below(_range_length(start, stop, step))

    def _choices_of_range(self, start: int, stop: int, step: int, weights: Iterable[float] | None = None, *,
                          cum_weights: Iterable[float] | None = None, k: int = 1) -> list[int]:
        w = None if weights is None else list(weights)
        c = None if cum_weights is None else list(cum_weights)
        return [start + step * j for j in self._weighted(_range_length(start, stop, step), w, c, k)]

    # -------------------- real-valued distributions  -------------------

    def uniform(self, a: float, b: float) -> float:
        """Get a random number in the range [a, b) or [a, b] depending on rounding."""
        return a + (b - a) * self.random()

    @overload
    def triangular(self, low: float = 0.0, high: float = 1.0, mode: float | None = None) -> float: ...
    @overload
    def triangular(self, low: int | float, high: int | float, mode: int | float | None) -> int | float: ...  # type: ignore[overload-cannot-match]  # (to mypy an int is a float)
    def triangular(self, low: int | float = 0.0, high: int | float = 1.0, mode: int | float | None = None) -> int | float:
        """Triangular distribution."""
        if mode is not None and _float(low) == _float(high):   # (the argument as it is given)
            self.random()
            return low
        return self._triangular(_float(low), _float(high), None if mode is None else _float(mode))

    def _triangular(self, low: float, high: float, mode: float | None) -> float:
        u = self.random()
        if mode is None:
            c = 0.5
        elif high == low:
            return low
        else:
            c = (mode - low) / (high - low)
        if u > c:
            u = 1.0 - u
            c = 1.0 - c
            low, high = high, low
        return low + (high - low) * _math.sqrt(u * c)

    def normalvariate(self, mu: float = 0.0, sigma: float = 1.0) -> float:
        """Normal distribution."""
        magic = 4 * _math.exp(-0.5) / _math.sqrt(2.0)
        while True:
            u1 = self.random()
            u2 = 1.0 - self.random()
            z = magic * (u1 - 0.5) / u2
            zz = z * z / 4.0
            if zz <= -_math.log(u2):
                break
        return mu + z * sigma

    def gauss(self, mu: float = 0.0, sigma: float = 1.0) -> float:
        """Gaussian distribution."""
        held = self.gauss_next
        self.gauss_next = None
        if held is not None:
            return mu + narrow(float, held) * sigma
        x2pi = self.random() * (2.0 * _math.pi)
        g2rad = _math.sqrt(-2.0 * _math.log(1.0 - self.random()))
        self.gauss_next = _math.sin(x2pi) * g2rad
        return mu + _math.cos(x2pi) * g2rad * sigma

    def lognormvariate(self, mu: float, sigma: float) -> float:
        """Log normal distribution."""
        return _math.exp(self.normalvariate(mu, sigma))

    def expovariate(self, lambd: float = 1.0) -> float:
        """Exponential distribution."""
        return -_math.log(1.0 - self.random()) / lambd

    def vonmisesvariate(self, mu: float, kappa: float) -> float:
        """Circular data distribution."""
        twopi = 2.0 * _math.pi
        if kappa <= 1e-6:
            return twopi * self.random()
        s = 0.5 / kappa
        r = s + _math.sqrt(1.0 + s * s)
        while True:
            u1 = self.random()
            z = _math.cos(_math.pi * u1)
            d = z / (r + z)
            u2 = self.random()
            if u2 < 1.0 - d * d or u2 <= (1.0 - d) * _math.exp(d):
                break
        q = 1.0 / r
        f = (q + z) / (1.0 + q * z)
        u3 = self.random()
        if u3 > 0.5:
            theta = (mu + _math.acos(f)) % twopi
        else:
            theta = (mu - _math.acos(f)) % twopi
        return theta

    def gammavariate(self, alpha: float, beta: float) -> float:
        """Gamma distribution.  Not the gamma function!"""
        if alpha <= 0.0 or beta <= 0.0:
            raise ValueError("gammavariate: alpha and beta must be > 0.0")
        if alpha > 1.0:
            ainv = _math.sqrt(2.0 * alpha - 1.0)
            bbb = alpha - _math.log(4.0)
            ccc = alpha + ainv
            while True:
                u1 = self.random()
                if not 1e-7 < u1 < 0.9999999:
                    continue
                u2 = 1.0 - self.random()
                v = _math.log(u1 / (1.0 - u1)) / ainv
                x = alpha * _math.exp(v)
                z = u1 * u1 * u2
                r = bbb + ccc * v - x
                if r + (1.0 + _math.log(4.5)) - 4.5 * z >= 0.0 or r >= _math.log(z):
                    return x * beta
        elif alpha == 1.0:
            return -_math.log(1.0 - self.random()) * beta
        else:
            while True:
                u = self.random()
                b = (_math.e + alpha) / _math.e
                p = b * u
                if p <= 1.0:
                    x = p ** (1.0 / alpha)
                else:
                    x = -_math.log((b - p) / alpha)
                u1 = self.random()
                if p > 1.0:
                    if u1 <= x ** (alpha - 1.0):
                        break
                elif u1 <= _math.exp(-x):
                    break
            return x * beta

    def betavariate(self, alpha: float, beta: float) -> float:
        """Beta distribution."""
        y = self.gammavariate(alpha, 1.0)
        if y:
            return y / (y + self.gammavariate(beta, 1.0))
        return 0.0

    def paretovariate(self, alpha: float) -> float:
        """Pareto distribution.  alpha is the shape parameter."""
        u = 1.0 - self.random()
        return float(u ** (-1.0 / alpha))

    def weibullvariate(self, alpha: float, beta: float) -> float:
        """Weibull distribution."""
        u = 1.0 - self.random()
        return float(alpha * (-_math.log(u)) ** (1.0 / beta))

    # -------------------- discrete  distributions  ---------------------

    def binomialvariate(self, n: int = 1, p: float = 0.5) -> int:
        """Binomial random variable.

        Gives the number of successes for n independent trials
        with the probability of success in each trial being p.
        """
        # Error check inputs and handle edge cases
        if n < 0:
            raise ValueError("n must be non-negative")
        if p <= 0.0 or p >= 1.0:
            if p == 0.0:
                return 0
            if p == 1.0:
                return n
            raise ValueError("p must be in the range 0.0 <= p <= 1.0")

        # Fast path for a common case
        if n == 1:
            return 1 if self.random() < p else 0

        # Exploit symmetry to establish:  p <= 0.5
        if p > 0.5:
            return n - self.binomialvariate(n, 1.0 - p)

        if n * p < 10.0:
            # BG: Geometric method by Devroye with running time of O(np).
            x = 0
            y = 0
            c = _math.log2(1.0 - p)
            if not c:
                return x
            while True:
                u = self.random()
                if u == 0.0:
                    continue  # Reject case where random() returned 0.0
                y += _math.floor(_math.log2(u) / c) + 1
                if y > n:
                    return x
                x += 1

        # BTRS: Transformed rejection with squeeze method by Wolfgang Hörmann
        setup_complete = False
        spq = _math.sqrt(n * p * (1.0 - p))  # Standard deviation of the distribution
        b = 1.15 + 2.53 * spq
        a = -0.0873 + 0.0248 * b + 0.01 * p
        c = n * p + 0.5
        vr = 0.92 - 4.2 / b
        alpha = 0.0
        lpq = 0.0
        m = 0
        h = 0.0

        while True:
            u = self.random()
            u -= 0.5
            us = 0.5 - _math.fabs(u)
            k = _math.floor((2.0 * a / us + b) * u + c)
            if k < 0 or k > n:
                continue
            v = self.random()

            # The early-out "squeeze" test substantially reduces
            # the number of acceptance condition evaluations.
            if us >= 0.07 and v <= vr:
                return k

            if not setup_complete:
                alpha = (2.83 + 5.1 / b) * spq
                lpq = _math.log(p / (1.0 - p))
                m = _math.floor((n + 1) * p)  # Mode of the distribution
                h = _math.lgamma(m + 1) + _math.lgamma(n - m + 1)
                setup_complete = True  # Only needs to be done once

            # Acceptance-rejection test.
            v *= alpha / (a / (us * us) + b)
            if _math.log(v) <= h - _math.lgamma(k + 1) - _math.lgamma(n - k + 1) + (k - m) * lpq:
                return k


class _Shared(Random):
    """The module's own generator: the runtime's (which seeds itself when first used)."""

    def _start(self, x: int | None) -> None:
        pass

    def seed(self, a: int | None = None) -> None:
        _seed(_entropy() if a is None else a)
        self.gauss_next = None

    def _next(self) -> u32:
        return u32(_word())

    def random(self) -> float:
        return random()

_inst: _Shared = _Shared()


def seed(a: int | None = None) -> None:
    """Initialize internal state from a seed."""
    _inst.seed(a)


def getrandbits(k: int) -> int:
    """getrandbits(k) -> x.  Generates an int with k random bits."""
    return _inst.getrandbits(k)


def randbytes(n: int) -> bytes:
    """Generate n random bytes."""
    return _inst.randbytes(n)


def randrange(start: int, stop: int | None = None, step: int = 1) -> int:
    """Choose a random item from range(stop) or range(start, stop[, step])."""
    return _inst.randrange(start, stop, step)


def randint(a: int, b: int) -> int:
    """Return random integer in range [a, b], including both end points."""
    return _inst.randint(a, b)


# choice(range(...)) and choices(range(...)) of typed code
def _snk_choice_of_range(start: int, stop: int, step: int) -> int:
    return _inst._choice_of_range(start, stop, step)


def _snk_choices_of_range(start: int, stop: int, step: int, weights: Iterable[float] | None = None, *,
                          cum_weights: Iterable[float] | None = None, k: int = 1) -> list[int]:
    return _inst._choices_of_range(start, stop, step, weights, cum_weights=cum_weights, k=k)


def choice[T](seq: list[T]) -> T:
    """Choose a random element from a non-empty sequence."""
    return seq[_inst._index_below(len(seq))]


def shuffle[T](x: list[T]) -> None:
    """Shuffle list x in place, and return None."""
    _inst.shuffle(x)


def sample[T](population: Iterable[T], k: int) -> list[T]:
    """Chooses k unique random elements from a population sequence."""
    pool = list(population)
    return [pool[j] for j in _inst._sample_indices(len(pool), k)]


def choices[T](population: list[T], weights: Iterable[float] | None = None, *,
               cum_weights: Iterable[float] | None = None, k: int = 1) -> list[T]:
    """Return a k sized list of population elements chosen with replacement."""
    w = None if weights is None else list(weights)
    c = None if cum_weights is None else list(cum_weights)
    return [population[j] for j in _inst._weighted(len(population), w, c, k)]


def uniform(a: float, b: float) -> float:
    """Get a random number in the range [a, b) or [a, b] depending on rounding."""
    return a + (b - a) * random()


def triangular(low: float = 0.0, high: float = 1.0, mode: float | None = None) -> float:
    """Triangular distribution."""
    return _inst.triangular(low, high, mode)


def normalvariate(mu: float = 0.0, sigma: float = 1.0) -> float:
    """Normal distribution."""
    return _inst.normalvariate(mu, sigma)


def gauss(mu: float = 0.0, sigma: float = 1.0) -> float:
    """Gaussian distribution."""
    return _inst.gauss(mu, sigma)


def lognormvariate(mu: float, sigma: float) -> float:
    """Log normal distribution."""
    return _inst.lognormvariate(mu, sigma)


def expovariate(lambd: float = 1.0) -> float:
    """Exponential distribution."""
    return _inst.expovariate(lambd)


def vonmisesvariate(mu: float, kappa: float) -> float:
    """Circular data distribution."""
    return _inst.vonmisesvariate(mu, kappa)


def gammavariate(alpha: float, beta: float) -> float:
    """Gamma distribution.  Not the gamma function!"""
    return _inst.gammavariate(alpha, beta)


def betavariate(alpha: float, beta: float) -> float:
    """Beta distribution."""
    return _inst.betavariate(alpha, beta)


def paretovariate(alpha: float) -> float:
    """Pareto distribution.  alpha is the shape parameter."""
    return _inst.paretovariate(alpha)


def weibullvariate(alpha: float, beta: float) -> float:
    """Weibull distribution."""
    return _inst.weibullvariate(alpha, beta)


def binomialvariate(n: int = 1, p: float = 0.5) -> int:
    """Binomial random variable."""
    return _inst.binomialvariate(n, p)

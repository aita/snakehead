# SPDX-License-Identifier: MIT
# An int far past 64 bits, and its negative, as an argument of the built-ins, the methods and the
# library's functions that take a size, a position, a count or a number: CPython's exception, or
# CPython's answer where any int will do. (std_compression_big_ints.py: the compressors'.)
import base64
import bisect
import calendar
import collections
import datetime
import hashlib
import heapq
import itertools
import math
import os
import random
import string
import struct
import textwrap
import time
from array import array
from collections import deque
from collections.abc import Callable


def show(name: str, big: int, f: Callable[[int], str]) -> None:
    sign = "-" if big < 0 else "+"
    try:
        text = f(big)
        print(name, sign, text if len(text) < 120 else text[:120])
    except (ValueError, OverflowError, IndexError, KeyError, TypeError, MemoryError, OSError, struct.error) as e:
        print(name, sign, type(e).__name__, e)


# The same of what the library, written in Python here, refuses in words or by a class of its own: that it ends.
def asked(name: str, big: int, f: Callable[[int], str]) -> None:
    try:
        text = f(big)
    except (ValueError, OverflowError, IndexError, struct.error):
        text = ""
    print(name, "asked", text == text)


def strings(b: int) -> None:
    s = "a\tbc"
    show("s[n]", b, lambda n: repr(s[n]))
    show("s[n:]", b, lambda n: repr(s[n:]))
    show("s[:n]", b, lambda n: repr(s[:n]))
    show("s[::n]", b, lambda n: repr(s[::n]))
    show("find", b, lambda n: repr(s.find("b", n)))
    show("rfind", b, lambda n: repr(s.rfind("b", 0, n)))
    show("index", b, lambda n: repr(s.index("b", n)))
    show("count", b, lambda n: repr(s.count("b", n)))
    show("startswith", b, lambda n: repr(s.startswith("a", n)))
    show("endswith", b, lambda n: repr(s.endswith("c", 0, n)))
    show("split", b, lambda n: repr(s.split("b", n)))
    show("rsplit", b, lambda n: repr(s.rsplit("b", n)))
    show("replace", b, lambda n: repr(s.replace("b", "x", n)))
    show("chr", b, lambda n: repr(chr(n)))
    show("hex", b, lambda n: repr(hex(n)))
    show("format d", b, lambda n: repr(f"{n:,d}"))
    show("format e", b, lambda n: repr(f"{n:e}"))
    show("% d", b, lambda n: repr("%d" % n))
    show("% x", b, lambda n: repr("%x" % n))


def short(b: int) -> None:
    if b < 0:   # (a width: a negative one adds nothing, the other is no memory's)
        show("ljust", b, lambda n: repr("a".ljust(n)))
        show("rjust", b, lambda n: repr("a".rjust(n)))
        show("center", b, lambda n: repr("a".center(n)))
        show("zfill", b, lambda n: repr("a".zfill(n)))
        show("expandtabs", b, lambda n: repr("a\tb".expandtabs(n)))
        show("str *", b, lambda n: repr("ab" * n))
        show("list *", b, lambda n: repr([1, 2] * n))
        show("bytes *", b, lambda n: repr(b"ab" * n))


def buffers(b: int) -> None:
    raw = b"abcb"
    show("bytes[n]", b, lambda n: repr(raw[n]))
    show("bytes[n:]", b, lambda n: repr(raw[n:]))
    show("bytes.find", b, lambda n: repr(raw.find(b"b", n)))
    show("bytes.count", b, lambda n: repr(raw.count(b"b", 0, n)))
    show("bytes.split", b, lambda n: repr(raw.split(b"b", n)))
    show("bytes.replace", b, lambda n: repr(raw.replace(b"b", b"x", n)))
    show("bytes([n])", b, lambda n: repr(bytes([n])))
    show("n in bytes", b, lambda n: repr(n in raw))
    show("bytes(n)", b, lambda n: repr(bytes(n)))
    show("bytearray(n)", b, lambda n: repr(bytearray(n)))
    show("pop", b, lambda n: repr(bytearray(raw).pop(n)))
    show("to_bytes", b, lambda n: repr(n.to_bytes(8, "little")))
    show("to_bytes size", b, lambda n: repr((5).to_bytes(n, "little")))
    show("array", b, lambda n: repr(array("h", [n])))
    show("array q", b, lambda n: repr(array("q", [n])))
    show("array[n]", b, lambda n: repr(array("i", [1])[n]))


def stores(b: int) -> None:
    raw = bytearray(b"ab")
    xs = [1, 2]
    for at, v in [(0, b), (b, 1), (b, b), (9, 300), (9, 3), (-3, 300)]:
        try:
            raw[at] = v
        except (ValueError, IndexError, OverflowError) as e:
            print("bytearray", type(e).__name__, e)
        try:
            xs[at] = v
        except IndexError as e:
            print("list", e)
    try:
        del xs[b]
    except IndexError as e:
        print("del", e)
    xs[b:] = [7]
    print(xs)
    del xs[:b]
    print(xs)


def containers(b: int) -> None:
    xs = [3, 1, 2]
    show("xs[n]", b, lambda n: repr(xs[n]))
    show("xs[n:]", b, lambda n: repr(xs[n:]))
    show("xs[::n]", b, lambda n: repr(xs[::n]))
    show("xs.pop", b, lambda n: repr([1].pop(n)))
    show("n in xs", b, lambda n: repr(n in xs))
    show("t[n]", b, lambda n: repr(tuple(xs)[n]))
    show("enumerate", b, lambda n: repr(list(enumerate("ab", n))))
    asked("deque[n]", b, lambda n: repr(deque([1, 2, 3])[n]))
    show("nlargest", b, lambda n: repr(heapq.nlargest(n, xs)))
    show("nsmallest", b, lambda n: repr(heapq.nsmallest(n, xs)))
    show("bisect", b, lambda n: repr(bisect.bisect_left([1, 2, 3], n)))
    show("most_common", b, lambda n: repr(collections.Counter("aab").most_common(n)))
    asked("islice", b, lambda n: repr(list(itertools.islice(xs, n))))
    asked("combinations", b, lambda n: repr(list(itertools.combinations(xs, n))))
    asked("batched", b, lambda n: repr(list(itertools.batched(xs, n))))
    show("count", b, lambda n: repr(next(itertools.count(n))))


def numbers(b: int) -> None:
    show("float", b, lambda n: repr(float(n)))
    show("float **", b, lambda n: repr(float(n**20)))
    show("1 / n", b, lambda n: repr(1 / n))
    show("round", b, lambda n: repr(round(n, -3)))
    show("round float", b, lambda n: repr(round(1.5, n)))
    show("pow", b, lambda n: repr(pow(3, n, 7)))
    show("1 << n", b, lambda n: repr(1 << n if n < 0 else 0 << n))
    show("1 >> n", b, lambda n: repr(1 >> n))
    show("hash", b, lambda n: repr(hash(n)))
    show("isqrt", b, lambda n: repr(math.isqrt(n)))
    asked("factorial", b, lambda n: repr(math.factorial(n)))   # (CPython's words name the largest C long: another on Windows)
    show("comb", b, lambda n: repr(math.comb(n, 2)))
    show("comb k", b, lambda n: repr(math.comb(5, n)))
    show("perm", b, lambda n: repr(math.perm(5, n)))
    show("gcd", b, lambda n: repr(math.gcd(n, 15)))
    show("ldexp", b, lambda n: repr(math.ldexp(1.0, n)))
    show("sqrt", b, lambda n: repr(math.sqrt(n)))
    show("log2", b, lambda n: repr(math.log2(n)))
    show("int base", b, lambda n: repr(int("12", n)))


def library(b: int) -> None:
    asked("date", b, lambda n: repr(datetime.date(n, 1, 1)))
    asked("fromordinal", b, lambda n: repr(datetime.date.fromordinal(n)))
    show("timedelta", b, lambda n: repr(datetime.timedelta(days=n)))
    show("isleap", b, lambda n: repr(calendar.isleap(n)))
    show("monthrange", b, lambda n: repr(calendar.monthrange(2024, n)))
    show("pack b", b, lambda n: repr(struct.pack("<b", n)))
    show("pack H", b, lambda n: repr(struct.pack("<H", n)))
    show("pack i", b, lambda n: repr(struct.pack("<i", n)))
    show("pack q", b, lambda n: repr(struct.pack("<q", n)))
    show("pack Q", b, lambda n: repr(struct.pack("<Q", n)))
    asked("unpack_from", b, lambda n: repr(struct.unpack_from("<b", b"abc", n)))
    show("randrange", b, lambda n: repr(random.Random(1).randrange(n)))
    show("getrandbits", b, lambda n: repr(random.Random(1).getrandbits(n) if n < 0 else 0))
    asked("shake", b, lambda n: repr(hashlib.shake_128(b"a").hexdigest(n) if n < 0 else ""))
    asked("blake2b", b, lambda n: repr(hashlib.blake2b(b"a", digest_size=n).hexdigest()))
    asked("pbkdf2", b, lambda n: repr(hashlib.pbkdf2_hmac("sha256", b"a", b"b", n)))
    asked("dklen", b, lambda n: repr(hashlib.pbkdf2_hmac("sha256", b"a", b"b", 1, n)))
    asked("urandom", b, lambda n: repr(os.urandom(n)))
    asked("strerror", b, lambda n: repr(os.strerror(n)))
    show("wrap", b, lambda n: repr(textwrap.wrap("a b c", n)))
    show("capwords", b, lambda n: repr(string.capwords("a b")[n:3]))
    show("b85", b, lambda n: repr(base64.b85encode(b"abc")[:n]))


def act(k: int, n: int) -> str:
    raw = b"abcb"
    if k == 0:   # append
        bytearray(raw).append(n)
    elif k == 1:   # insert at
        bytearray(raw).insert(n, 1)
    elif k == 2:   # insert of
        bytearray(raw).insert(1, n)
    elif k == 3:   # remove
        bytearray(raw).remove(n)
    elif k == 4:   # xs.insert
        [1].insert(n, 2)
    elif k == 5:   # rotate
        deque([1, 2, 3]).rotate(n)
    elif k == 6:   # sleep
        time.sleep(n)
    elif k == 7:   # close
        os.close(n)
    return "done"


def actions(b: int) -> None:
    for k in range(8):
        if k in (5, 7):
            asked(f"action {k}", b, lambda n: act(k, n))
        else:
            show(f"action {k}", b, lambda n: act(k, n))


def main() -> None:
    for b in (10**30, -(10**30)):
        strings(b)
        short(b)
        buffers(b)
        stores(b)
        containers(b)
        numbers(b)
        library(b)
        actions(b)


main()

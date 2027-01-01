# SPDX-License-Identifier: MIT
# snakehead: mode=python
# sys as a value, and what of it the compiler does not know
import sys, io, os
orig = getattr(sys, "stdout"); print(orig is sys.stdout)
def f(m): return m.maxsize > 0
print(f(sys))
print(sys.int_info.bits_per_digit, sys.get_int_max_str_digits())
print(hasattr(sys, "nope"), sys.version_info >= (3, 8), sys.version_info.major, sys.version_info[:2], tuple(sys.version_info)[:2], sys.byteorder, sys.float_info.max > 1, sys.getrecursionlimit() > 0, sys.platform != "", len(sys.argv))
print(sys.hash_info.width, sys.maxunicode, sys.intern("a"))
from sys import version_info, exc_info, maxsize
print(version_info[0], version_info > (3,), sys.version_info.releaselevel, sys.version.split()[0][:4], sys.hexversion >> 24)
try: 1 / 0
except ZeroDivisionError as e: t, v, tb = sys.exc_info(); print(t, v is e, tb is e.__traceback__, exc_info()[0])
print(sys.exc_info())
print(getattr(sys, "zzz", None), hasattr(sys, "version"), sys.__name__)

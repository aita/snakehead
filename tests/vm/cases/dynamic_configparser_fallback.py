# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""configparser: a fallback of any type is given back as it is."""
import configparser

c = configparser.ConfigParser()
c.read_string("[a]\nx=1\nb=yes\nf=2.5\n")
s: str = c.get("a", "x")
n: int = c.getint("a", "x", fallback=3)
f: float = c.getfloat("a", "q", fallback=1.5)
o: str | None = c["a"].get("zz")
print(s, n, f, o, c["a"].get("x"), c["a"].getint("zz"), c["a"].getint("x"), c["a"].getfloat("f", 2.0), c["a"].getboolean("b"), c["a"].getint("zz", 4))
for bad in ("zz", "x"):
    try:
        print(c.get(bad, bad))
    except configparser.Error as e:
        print(type(e).__name__, e)
def same(x): return x
print(c.getfloat("a", "y", fallback=2), c.getfloat("a", "x"), c.get("a", "z", fallback=None), c.get("a","z",fallback=3), c.getint("a","q",fallback="s"), c.getboolean("a","q",fallback=None), c.getint("a", "q", fallback=None))
print(same(c).getfloat("a", "y", fallback=2), same(c)["a"].getfloat("zz", 1), c["a"].get("zz", 5), c["a"].getfloat("zz", fallback=1), c.getfloat("a", "zz", fallback=same([1])), c.getboolean("a", "zz", fallback=0))

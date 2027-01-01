# snakehead: mode=python
"""The functions of re with a pattern and a text of no known type, and functions of re held as values."""
import re
cache = {}
def rx(p):
    if p not in cache: cache[p] = re.compile(p)
    return cache[p]
def f(p, s): return re.match(p, s), re.sub(p, "-", s), re.split(p, s), re.findall(p, s)
r = f("a", "banab")
print(r[0], r[1:])
x = 1
x = "a+"
print(re.search(x, "baac").group(), rx(x).sub(lambda m: m.group().upper(), "baac"))
print(rx("(?P<k>b)").match("b").groupdict(), rx(x).pattern)
import collections
import re as R
q = collections.deque([1])
q.append("a")
print(q, isinstance(q, collections.deque), R.compile("a", R.I).match("A").group())
dq: collections.deque[int] = q
print([m.group() for m in R.finditer("a|b", "cab", flags=R.M)], collections.Counter(R.findall("[a-z]", "abca")).most_common(1))
fs = [R.match, R.search, collections.deque]
print(fs[0]("a", "ab"), fs[1]("b", "ab").start(), fs[2]("ab"))

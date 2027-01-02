# snakehead: mode=python
# Slices given to the methods of a class, isinstance(i, slice), and slice() objects as the index of a built-in sequence.
class Vec:
    def __init__(self, xs): self.xs = list(xs)
    def __len__(self): return len(self.xs)
    def __getitem__(self, i):
        if isinstance(i, slice):
            return Vec(self.xs[i])
        return self.xs[i]
    def __setitem__(self, i, v):
        if isinstance(i, slice):
            self.xs[i] = list(v)
        else: self.xs[i] = v
    def __repr__(self): return f"Vec({self.xs})"
v = Vec(range(6))
print(v[1:3], v[::2], v[-1], v[:], v[::-1])
v[1:3] = [7]
print(v, len(v))


class S:
    def __getitem__(self, k): return k
s = S()
print(s[1:2], s[::], s[1:2:3], s[1, 2:3], s["a":"b"])
k = s[1:5]
print(k.start, k.stop, k.step, type(k).__name__, k == slice(1, 5), k.indices(3))


xs = list(range(10))
sl = slice(2, 8, 2)
print(xs[sl], "abcdefghij"[sl], tuple(xs)[sl], sl)
print(xs[slice(3)], xs[slice(None, None, -1)])


class Grid:
    def __init__(self): self.d = {}
    def __getitem__(self, key):
        r, c = key
        if isinstance(r, slice) or isinstance(c, slice): return "slice"
        return self.d.get((r, c), 0)
    def __setitem__(self, key, v): self.d[key] = v
g = Grid(); g[1, 2] = 5
print(g[1, 2], g[0, 0], g[1:, 2])


def get(o, i): return o[i]
print(get([1, 2, 3], slice(1, None)), isinstance(slice(1), slice), isinstance(3, (slice, int)))


class Log:
    def __init__(self): self.log = []
    def __getitem__(self, i): self.log.append(("get", i)); return i
    def __setitem__(self, i, v): self.log.append(("set", i, v))
    def __delitem__(self, i): self.log.append(("del", i))
t = Log()
def f(n): print("f", n); return n
t[f(1):f(2)] = f(3)
del t[1:], t[2]
t[:, 1] ; t[1:2, ::3] = 5
print(t.log)
xs = [1, 2, 3, 4, 5]
s = slice(1, 3)
xs[s] = [9]; print(xs); del xs[slice(0, 1)]; print(xs)
b = bytearray(b"abcdef"); b[slice(0, 2)] = b"X"; print(b, b[slice(1, 3)], b"abc"[slice(None, None, -1)])
print(range(10)[slice(2, 8, 3)], (1, 2, 3)[slice(-2, None)])
print(slice(1).indices(5), slice(None, None, -1).indices(5), slice(-3, 100, 2).indices(10), hash(slice(1, 2)) == hash(slice(1, 2)))
for bad in (lambda: slice(), lambda: slice(1, 2, 3, 4), lambda: slice(1, 2, 0).indices(3), lambda: [1][slice("a", None)], lambda: slice(0).indices(-1), lambda: {}[s], lambda: s.nope):
    try: print(bad())
    except Exception as e: print(type(e).__name__, e)
print(type(s), slice, repr(slice), isinstance(s, slice), isinstance([], slice), {s: 1}[slice(1, 3)])
print(slice(1, 2) == slice(1, 2, None), slice(1) != slice(2), s)


class Text:
    def __init__(self, s): self.s = s
    def __getitem__(self, i):
        match i:
            case slice(): return "sl " + self.s[i]
            case int(): return self.s[i]
    def cut(self, a, b): return self[a:b]
t = Text("hello")
print(t[1:3], t[0], t.cut(2, None))
def first(seq, n): return seq[:n]
print(first(t, 2), first("xyz", 2), first([1, 2, 3], 1))
n = 0
for w in [t, "abcdef", [1, 2, 3]]: n += len(w[1:])
print(n)


class Echo:
    def __getitem__(self, i):
        return i


def turned(make):
    return make()[::-1]


print(turned(lambda: Echo()), turned(lambda: [1, 2]), turned(lambda: "ab"))

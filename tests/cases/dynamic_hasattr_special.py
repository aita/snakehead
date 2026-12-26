# snakehead: dynamic
# hasattr() of the names every object, class, function... has, and getattr(x, "__dict__") and "__class__".
class U:
    def __init__(self, n): self.n = n
class S:
    __slots__ = ("a",)
class I(U):
    def __iter__(self): return iter([1])
    def __len__(self): return 1
def f(): pass
def g(): yield 1
names = ["__dict__", "__class__", "__eq__", "__iter__", "__len__", "__getitem__", "__call__", "__enter__", "__next__", "__name__", "__doc__", "__module__", "__add__", "__hash__", "__str__", "__init__", "__contains__", "append", "keys", "read", "n", "__float__", "__int__", "__index__", "__qualname__", "__lt__", "__bool__", "__setitem__", "__await__", "__fspath__", "__wrapped__", "__reversed__", "__exit__", "__slots__", "__bases__", "__mro__", "__abs__", "__self__", "__func__", "__code__", "__defaults__"]
vals = [("U()", U(1)), ("S()", S()), ("I()", I(1)), ("U", U), ("f", f), ("g()", g()), ("3", 3), ("True", True), ("2.5", 2.5), ("''", ""), ("b''", b""), ("[]", []), ("()", ()), ("{}", {}), ("set()", set()), ("None", None), ("exc", ValueError("x")), ("lambda", lambda: 0), ("bound", [].append), ("int", int), ("range", range(3)), ("it", iter([])), ("ba", bytearray(b"")), ("fs", frozenset())]
for t, v in vals:
    try:
        print(t, *[n for n in names if hasattr(v, n)])
    except TypeError as e:
        print(t, "ERR", e)


class V:
    def __init__(self, n): self.n = n
def got(o): return getattr(o, "__dict__", None), getattr(o, "__class__", None).__name__, getattr(o, "__dict__", {})
for v in [V(3), 3, "a"]: print(got(v))
def h(o):
    try: return getattr(o, "__eq__", None)
    except TypeError as e: return str(e)[:8]
print(getattr(V(1), "__iter__", 5), getattr(V(1), "__len__", None))
print(getattr(V(1), "__dict__"), getattr(V(1), "__class__").__name__)
print(hasattr(object(), "__dict__"), hasattr(object(), "__eq__"))

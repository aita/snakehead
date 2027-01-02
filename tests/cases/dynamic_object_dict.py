# snakehead: mode=python
"""x.__dict__ and vars(x) held, read, written through, and updated from keywords."""
class C:
    def __init__(self, a): self.a = a; self.b = "x"
def f(o): return o.__dict__, vars(o)
c = C(1)
c.z = 5
print(f(c), f(C("q"))[0]["b"], c.__dict__)
for k, v in c.__dict__.items(): print(k, v)
d = f(c)[0]
d["a"] = "new"; d["w"] = 9
print(c.a, c.w, len(d), "w" in d, sorted(d), dict(d), {**d}, list(d.values()), d == {"a": "new", "b": "x", "z": 5, "w": 9}, isinstance(d, dict), d.get("no", 3))
print(d.setdefault("k", []), c.k)
try: d["nope"]
except KeyError as e: print("KeyError", e)
class Bag:
    def __init__(self, **kw): self.__dict__.update(kw)
    def __repr__(self): return "Bag(" + ", ".join(f"{k}={v!r}" for k, v in self.__dict__.items()) + ")"
    def __eq__(self, o): return isinstance(o, Bag) and self.__dict__ == o.__dict__
b = Bag(x=1, y="a")
print(b, b.x, b == Bag(x=1, y="a"), b == Bag(x=1), vars(b), len(vars(b)))
def g(**kw): return sorted(kw.items())
print(g(**b.__dict__), "%(x)s" % b.__dict__, "{x}{y}".format(**vars(b)), vars(b) | {"q": 1})
e2 = Bag(); e2.__dict__.update(b.__dict__)
print(e2)

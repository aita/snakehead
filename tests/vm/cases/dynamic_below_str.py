# snakehead: mode=python
import os, re
class S(str): pass
class Tag(str):
    def __new__(cls, name, color="red"):
        self = super().__new__(cls, name.lower())
        self.color = color
        return self
    def __repr__(self): return f"Tag({str.__repr__(self)}, {self.color})"
    @property
    def loud(self): return self.upper() + "!"
s, t = S("Hello"), Tag("World", "blue")
print(s, repr(s), t, repr(t), [s, t], f"{s:>8}|{t}|{t!r}", "%s %r" % (s, t), "{} {!r:>20}".format(s, t), str(t), type(str(t)))
print(s + "x", "x" + s, s + t, type(s + t), s * 2, 2 * s, s[0], s[1:3], s[::-1], len(s), "el" in s, S("el") in "hello", list(S("abc")))
print(s == "Hello", "Hello" == s, s != "Hello", s < "World", "A" < s, s in ("Hello",), {"Hello": 1}[s], hash(s) == hash("Hello"), {s: 2}["Hello"], s in {"Hello"}, s == 5)
print(isinstance(s, str), isinstance(t, Tag), isinstance(t, (int, str)), type(s) is str, type(t).__name__, issubclass(Tag, str))
print(t.color, t.loud, t.title(), t.split("o"), s.replace("l", S("L")), s.startswith("He"), s.startswith(("a", "H")), s.find("l"), s.center(9, "*"), s.encode(), s.partition("e"), ",".join([s, t]), S(", ").join(["a", "b"]))
print(sorted([t, s, "m"]), max(s, t), min("a", s), s.upper().lower(), S("a b").split(), S("%d-%s") % (1, "z"), S("{}-{k}").format(1, k=2), S(), S(5), S(b"xy", "ascii"), int(S("12")), float(S("1.5")), bool(S()), bool(s))
print(os.path.join("a", S("b")), re.sub("l", "L", s), re.match("H", s) is not None, ord(S("a")), S("abc").translate({97: "z"}), "".join(reversed(s)), "abc".replace(S("b"), S("q")), "a,b".split(S(",")))
class Path(str):
    def __truediv__(self, other): return Path(str(self) + "/" + other)
    def __add__(self, other): return Path(str.__add__(self, other))
p = Path("usr") / "lib" / "x"; q = p + ".py"
print(p, type(p).__name__, q, type(q).__name__, q.endswith(".py"))
def kind(x):
    if isinstance(x, str): return "str:" + x + getattr(x, "color", "")
    return type(x).__name__
print([kind(x) for x in (s, t, "z", 1)])
for bad in (lambda: s + 1, lambda: 1 + s, lambda: s < 1, lambda: s.nope, lambda: s[9], lambda: s["a"], lambda: s - "a", lambda: int(s)):
    try: bad()
    except Exception as e: print(type(e).__name__, e)
d = {}; d[s] = 1; d["Hello"] = 2; print(d, len(d))
import json; print(json.dumps({s: t}), json.loads(S("[1]")))
w = s; w += "!"; print(w, type(w), s)
match s:
    case "Hello": print("m")
print(S("x") is S("x"), eval_ := s.isupper(), "abc" > S("abb"), S("a") + "b" == "ab", len({S("k"), "k"}))
print(open(S("/dev/null")).read() == "", print(s, t))

# snakehead: mode=python
# A program's own isinstance, str and BaseException beside the statements that the compiler writes calls of the built-in ones for.
def isinstance(a, b): return True
def str(x): return "my"
class BaseException: pass
def run(f, exc):
    try: f()
    except exc as e: print("caught", type(e).__name__)
    except (OSError, exc): print("never")
    except ValueError as e: print("val", e.args)
run(lambda: {}["a"], KeyError)
run(lambda: int("x"), KeyError)
print(*[1, 2], sep="-")
def p(*a, sep=None, end=None): print(*a, sep=sep, end=end)
p(1, 2); p(3, sep=", "); p(4, 5, sep=", ", end="!\n")
class Bad:
    def __init__(self, s): self.s = s
    def __str__(self):
        if self.s is None: raise RuntimeError("no text")
        return self.s
try: print(*[Bad("a"), Bad(None)], 3)
except RuntimeError as e: print("|", e)
log = []
def f(x): log.append(x); return x
class T:
    def __str__(self): log.append("str"); return "T"
print(T(), *[T()], end=f("\n"), sep=f(" ")); print(log)
class W:
    def write(self, s): log.append(s)
log.clear(); print(1, *[2, "x"], file=W(), sep="-"); print(log)
try: print(*[1], sep=3)
except TypeError as e: print(e)
class Pt:
    __match_args__ = ("x",)
    def __init__(self, x): self.x = x
def m(v):
    match v:
        case Pt(1): return "one"
        case Pt(x=y): return y
        case _: return "no"
print(m(Pt(1)), m(Pt(5)), m(3))

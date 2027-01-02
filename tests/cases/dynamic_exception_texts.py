# snakehead: mode=python
# The texts of exceptions with one of their own: OSError's, KeyError's, a class's __str__ or __repr__, an exception in an exception's args.
# Imported by a program too (tests/loading_test.py --corpus 1, and --compiled).
def show(e):
    print(e, "|", repr(e), "|", str(e), "|", f"{e}", "|", [e], "|", type(e).__name__, e.args)


class Mine(Exception):
    def __str__(self): return "mine!"


class Two(ValueError):
    def __init__(self, a, b): super().__init__(a, b); self.a = a


class R(Exception):
    def __repr__(self): return "RR"
show(OSError(2, "No such file", "a"))
show(OSError(2, "x"))
show(OSError("one"))
show(FileNotFoundError(2, "No", "f"))
show(KeyError("k"))
show(KeyError("a", 1))
show(KeyError())
show(ValueError())
show(ValueError("v"))
show(ValueError(1, "b"))
show(Mine("m"))
show(Two(1, 2))
show(R("q"))
show(StopIteration(3))
show(SystemExit(4))
def t(f):
    try: f()
    except Exception as e: show(e)
t(lambda: {}["z"])
t(lambda: int("x"))
t(lambda: [][1])
t(lambda: 1 / 0)
show(SyntaxError("bad"))
show(AttributeError("aa"))


class Ob:
    def __repr__(self): return "ob"
show(OSError(2, Ob()))
show(OSError(2, [1], Ob()))
show(OSError(Ob(), 2))
show(OSError(2, "x", "a", 2, "b"))
show(OSError((1, 2)))
show(OSError(1, 2, 3))
show(PermissionError(13, "p", b"q"))


class MyOs(OSError): pass


class MyOs2(OSError):
    def __str__(self): return "own " + str(self.args)
show(MyOs(2, "x", "y"))
show(MyOs2(2, "x", "y"))
show(KeyError((1, 2)))
show(KeyError(Ob()))
show(KeyError(["a"]))
show(ValueError(OSError(2, "in", "f")))
show(ValueError(KeyError("z")))
show(ValueError(Mine("d")))
show(ValueError([Mine(1), R(2)]))


class K2(KeyError): pass
show(K2("q"))
show(K2(("a",)))

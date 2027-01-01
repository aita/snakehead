# snakehead: mode=python
class D(ExceptionGroup):
    def __init__(self, message, excs):
        super().__init__(message, excs)
        self.code = 7
    def derive(self, excs):
        return D(self.message, excs)
class P(ExceptionGroup): pass
class Bad(ExceptionGroup):
    def derive(self, e): return 5
class NoSplit(ExceptionGroup):
    def split(self, e): return 5
class One(ExceptionGroup):
    def split(self, e): return (1,)
def t(f):
    try: print(repr(f()))
    except BaseException as e: print(type(e).__name__, e)
g = ExceptionGroup("a", [ValueError(1), TypeError(2)])
t(lambda: ExceptionGroup("a", []))
t(lambda: ExceptionGroup(1, [ValueError()]))
t(lambda: ExceptionGroup("a", ValueError()))
t(lambda: ExceptionGroup("a", {ValueError()}))
t(lambda: ExceptionGroup("a", [ValueError(), 3]))
t(lambda: ExceptionGroup("a", [KeyboardInterrupt()]))
t(lambda: P("a", [KeyboardInterrupt()]))
t(lambda: BaseExceptionGroup("a", [KeyboardInterrupt()]))
t(lambda: BaseExceptionGroup("a", [ValueError()]))
t(lambda: BaseExceptionGroup("a", []))
t(lambda: BaseExceptionGroup("a", 5))
t(lambda: type(BaseExceptionGroup("a", [ValueError()])))
for c in (3, int, [ValueError], (ValueError, 3), None):
    t(lambda: g.split(c)); t(lambda: g.subgroup(c))
t(lambda: g.split(()))
t(lambda: g.split(lambda e: True))
t(lambda: g.split((KeyError, TypeError)))
t(lambda: D("x", [ValueError(), ExceptionGroup("y", (OSError(), ValueError()))]).split(ValueError)[0].code)
t(lambda: Bad("a", [ValueError(), TypeError()]).split(ValueError))
t(lambda: Bad("a", [ValueError(), TypeError()]).split(Bad))
t(lambda: ExceptionGroup("a", (e for e in [ValueError()])))
t(lambda: ExceptionGroup("a", [ValueError]))
t(lambda: ExceptionGroup("a", "b"))
def s(T, exc):
    try: raise exc
    except* T as e: kept = e
    return kept
t(lambda: s(ExceptionGroup, g))
t(lambda: s(int, g))
t(lambda: s((ValueError, ExceptionGroup), g))
t(lambda: s((ValueError, 3), g))
t(lambda: s(ValueError, ValueError(4)))
t(lambda: s(3, ValueError(4)))
t(lambda: s(ValueError, NoSplit("a", [ValueError(), TypeError()])))
t(lambda: s(ValueError, One("a", [ValueError(), TypeError()])))
t(lambda: s(D, g))
l = [ValueError(1)]; h = ExceptionGroup("l", l); l.append(TypeError())
print(repr(h), h.args, h.exceptions, len(h.exceptions))
print(ExceptionGroup.__name__, ExceptionGroup.__module__, ExceptionGroup, BaseExceptionGroup)
print(issubclass(D, Exception), issubclass(D, ValueError), D.__name__)
def deep(e):
    for i in range(50): e = ExceptionGroup(str(i), [e])
    return e
x = deep(ValueError("d"))
y = x.subgroup(ValueError); print(y is x)
y = x.subgroup(lambda e: isinstance(e, ValueError)); print(y is x, y.message)
e = ExceptionGroup("n", [ValueError(1), ExceptionGroup("m", [TypeError(2)])]); e.add_note("note")
q = e.subgroup(TypeError); print(q.__notes__, q.__notes__ is e.__notes__, q.__cause__)
try: g.message = 5
except AttributeError: print("ro")
def gen():
    for x in [ValueError(1), None, KeyError(2), ExceptionGroup("q", [ValueError(3), KeyError(4)])]:
        try:
            if x: raise x
            yield "none"
        except* ValueError as e: yield ("v", repr(e))
        except* KeyError as e: yield ("k", repr(e))
print(list(gen()))
def two():
    try:
        try: raise ExceptionGroup("o", [ValueError(1), KeyError(2)])
        except* ValueError as e:
            try: raise ExceptionGroup("i", [OSError(1), KeyError(5)])
            except* OSError as f: print(repr(e), repr(f))
    except* KeyError as z: print(repr(z), z.exceptions)
two()
except_ = [str(type(v)) for v in (g, x)]
print(except_)
match g:
    case ExceptionGroup(message=m): print("m", m)

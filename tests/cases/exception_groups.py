import traceback
class Bad(Exception):
    def __init__(self, code: int) -> None:
        super().__init__(f"code {code}")
        self.code = code
class Stop(BaseException): pass
class Mine(ExceptionGroup):
    pass
def collect(errors: list[Exception]) -> None:
    if errors:
        raise ExceptionGroup("several", errors)
def work(errors: list[Exception]) -> int:
    n = 0
    try:
        collect(errors)
    except* Bad as e:
        for x in e.exceptions:
            if isinstance(x, Bad): n += x.code
            elif isinstance(x, ExceptionGroup): n += 100 * len(x.exceptions)
    except* (ValueError, TypeError) as e:
        print(e.message, len(e.exceptions), repr(e), str(e))
        n += 1000
    else:
        print("nothing")
    return n
print(work([]), work([Bad(1), Bad(2)]), work([Bad(1), ValueError("v"), ExceptionGroup("in", [Bad(5), TypeError()])]))
try:
    work([Bad(1), KeyError("k")])
except ExceptionGroup as g:
    print(repr(g), g.__context__ is None, len(g.args))
    a, b = g.split(KeyError)
    if a is not None and b is not None: print(repr(a), b, b.message)
    c = g.subgroup(lambda e: isinstance(e, KeyError))
    if c is not None:
        first = c.exceptions[0]
        print(c.message, first)
def f(x: Exception) -> str:
    if isinstance(x, BaseExceptionGroup): return "group " + x.message
    if isinstance(x, ExceptionGroup): return "never"
    return "plain"
print(f(ValueError()), f(ExceptionGroup("g", [ValueError()])), f(Mine("m", [ValueError()])))
try:
    try:
        raise Stop()
    except* Stop as s:
        print(repr(s))
        raise ValueError(2)
except ValueError as v:
    w = v.__context__
    if w is not None: print(repr(w))
def h(x: ExceptionGroup[ValueError]) -> int: return len(x.exceptions)
print(h(ExceptionGroup("q", [ValueError(), ValueError()])))
b2 = BaseExceptionGroup("z", [ValueError()])
print(isinstance(b2, ExceptionGroup))

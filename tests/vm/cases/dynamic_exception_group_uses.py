# snakehead: mode=python
class D(ExceptionGroup):
    def __init__(self, message, excs):
        super().__init__(message, excs)
        self.code = 7
    def derive(self, excs):
        return D(self.message, excs)
class E(Exception):
    def __init__(self, c): self.c = c
g = D("m", [E(1), ValueError(2), E(3)])
print(g.exceptions[0].c, g.split(E)[0].code, [x.c for x in g.split(E)[0].exceptions])
try: raise g
except* E as e:
    print(sum(x.c for x in e.exceptions), e.code)
except* Exception as e: print("rest", e.exceptions)
def walk(e):
    if isinstance(e, BaseExceptionGroup):
        for x in e.exceptions: yield from walk(x)
    else: yield e
print(list(walk(ExceptionGroup("z", [g, OSError(1)]))))
print({ExceptionGroup: 1}[ExceptionGroup], ExceptionGroup.__name__)
EG = ExceptionGroup
try: raise EG("q", [E(4)])
except* E as e: print(e.exceptions[0].c)
fs = [ExceptionGroup, ValueError]
print(fs[0]("w", [E(2)]).message)
print(BaseExceptionGroup("", [E(2)]).__class__, isinstance(g, (int, BaseExceptionGroup)))
from contextlib import suppress
with suppress(ValueError):
    raise ExceptionGroup("s", [ValueError(1)])
try:
    with suppress(ValueError):
        raise ExceptionGroup("s", [ValueError(1), E(2)])
except Exception as e: print(repr(e))

# snakehead: mode=python
import sys
def show(e, d=0):
    print("  " * d, type(e).__name__, e, "|", repr(e.__context__), repr(e.__cause__), e.__suppress_context__)
    if isinstance(e, BaseExceptionGroup):
        for x in e.exceptions: show(x, d + 1)
def run(exc, body=None):
    try:
        try:
            if exc is not None: raise exc
        except* ValueError as e:
            print("V", repr(e), type(e), sys.exception() is e)
            if body: body(e)
        except* (TypeError, OSError) as e:
            print("T", repr(e))
            if body: body(e)
        else:
            print("else")
        finally:
            print("finally")
    except BaseException as e:
        show(e)
    print(sys.exception())
run(None)
run(ValueError(1))
run(KeyError(1))
g = ExceptionGroup("a", [ValueError(1), ExceptionGroup("b", [TypeError(2), ValueError(3)]), OSError(4), KeyError(5)])
run(g)
def fail(e): raise RuntimeError("in")
run(g, fail)
run(ValueError(1), fail)
def again(e): raise
run(g, again)
run(ValueError(1), again)
def same(e): raise e
run(g, same)
run(BaseExceptionGroup("k", [KeyboardInterrupt(), ValueError(2)]))
run(ExceptionGroup("only", [ValueError(1)]))
def static():
    try:
        raise ExceptionGroup("x", [ValueError(1), KeyError(2)])
    except* ValueError:
        raise
static_ = None
try: static()
except ExceptionGroup as e: show(e)
try:
    try: static()
    except* KeyError as e: raise KeyError("new") from e
except Exception as e: show(e)
print(isinstance(g, Exception), issubclass(ExceptionGroup, Exception), issubclass(BaseExceptionGroup, Exception), isinstance(BaseExceptionGroup("k", [KeyboardInterrupt()]), Exception))
def gen():
    try:
        yield 1
    except* ValueError as e:
        yield e
        try: yield sys.exception() is e
        except KeyError: pass
        raise
x = gen(); next(x)
print(repr(x.throw(ValueError(3))))
print(next(x))
try: next(x)
except Exception as e: show(e)
for i in range(3):
    try:
        if i == 1: raise ValueError(i)
        if i == 2: raise ExceptionGroup("n", [ExceptionGroup("m", [ValueError(1)]), TypeError()])
    except* ValueError as e:
        for z in range(3):
            if z: break
        print(i, repr(e))
    except* TypeError: print("te")

# snakehead: mode=python
import traceback, sys
def f():
    raise ValueError("deep\nline")
def rec(n):
    if n == 0: raise KeyError("r")
    rec(n - 1)
def g():
    es = []
    try: f()
    except ValueError as e:
        es.append(e); e.add_note("a note\nx")
    try: raise TypeError(3) from es[0]
    except TypeError as e: es.append(e)
    try: rec(9)
    except KeyError as e: es.append(e)
    es.append(ExceptionGroup("inner", [KeyError("k"), OSError(2, "no"), ExceptionGroup("in2", [IndexError()])]))
    raise ExceptionGroup("outer", es)
def show(e, **k):
    print_text("".join(traceback.format_exception(e, **k)))
def print_text(text):
    # (without CPython's carets, and the file's directory)
    for line in text.split("\n"):
        if 'File "' in line:
            line = line.split('"')[0] + line[line.rindex("/") + 1:] if "/" in line else line.split('"')[0] + line.split('"', 1)[1]
        if not line.strip(" |") or line.strip(" |~^"):
            print(line)
try: g()
except ExceptionGroup as e:
    e.add_note("on group")
    show(e); show(e, limit=1); show(e, chain=False); print(traceback.format_exception_only(e)); print_text(traceback.format_exc())
def nest(n):
    x = ValueError(n)
    for i in range(n): x = ExceptionGroup("l%d" % i, [x, OSError(i)])
    return x
show(nest(12))
show(ExceptionGroup("many", [ValueError(i) for i in range(17)]))
show(ExceptionGroup("many", [ValueError(i) for i in range(16)]))
s = ValueError("shared")
a, b = KeyError("a"), KeyError("b"); a.__cause__ = s; b.__cause__ = s; s.__context__ = b
show(ExceptionGroup("shared", [a, b]))
show(ExceptionGroup("twice", [a, a, ExceptionGroup("again", [s, b])]))
try:
    try: g()
    except* ValueError: raise RuntimeError("in handler")
    except* TypeError: raise
except BaseException as e: show(e)
try: raise ExceptionGroup("c", [ValueError()])
except ExceptionGroup as e:
    try: raise KeyError("ctx")
    except KeyError as k: show(k)

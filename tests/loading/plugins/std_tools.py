import contextlib
import gc
import importlib
import io
import logging
import sys
import traceback


@contextlib.contextmanager
def entered(name):
    print("in", name)
    try:
        yield name.upper()
    finally:
        print("out", name)


with entered("a") as x, contextlib.nullcontext(3) as y:
    print(x, y)
with contextlib.suppress(KeyError):
    {}["none"]
out = io.StringIO()
with contextlib.redirect_stdout(out):
    print("kept")
print(repr(out.getvalue()))
log = logging.getLogger("plug")
handler = logging.StreamHandler(sys.stdout)
handler.setFormatter(logging.Formatter("%(levelname)s:%(name)s:%(message)s"))
log.addHandler(handler)
log.setLevel(logging.INFO)
log.info("x %d", 3)
log.debug("not shown")
try:
    1 / 0
except ZeroDivisionError as e:
    print(traceback.format_exception_only(e))
gc.collect()
print(importlib.import_module("json").dumps([1]), importlib.import_module("std_shared").day)
try:
    importlib.import_module("nowhere")
except ModuleNotFoundError as e:
    print(e)
try:
    import std_api

    print(std_api.words("last words"))
except ImportError:
    print("none")

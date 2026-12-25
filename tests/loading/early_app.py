"""The doc."""
from __future__ import annotations
import early_setup
import early_api as api
import sys
import importlib
print("app", api.N)
def late() -> None:
    import early_lazy as lazy
    print("late", lazy.L)
def unused() -> None:
    import early_bad as bad
    print(bad.__name__)
m = importlib.import_module("early_late")
late()
if len(sys.argv) > 9:
    unused()
print(m.go())
try:
    importlib.import_module("early2")
except Exception as e:
    print(type(e).__name__, e)

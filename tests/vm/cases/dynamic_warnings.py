# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""warnings: filters, once a place, recorded, as errors, showwarning replaced, deprecated()."""
import os
import sys
import warnings
from warnings import warn, catch_warnings

sys.stderr = sys.stdout
warnings.formatwarning = lambda message, category, filename, lineno, line=None: f"{os.path.basename(filename)}:{lineno}: {category.__name__}: {message}\n"
warnings.warn("plain")
for i in range(3): warnings.warn("loop", RuntimeWarning)
warn("old", DeprecationWarning)
warn("old2", PendingDeprecationWarning)
warnings.warn(
    "two lines", UserWarning)
with catch_warnings(record=True) as log:
    warnings.simplefilter("always")
    for i in range(2): warn("x", DeprecationWarning, stacklevel=2)
    warn(UserWarning("obj", 3))
print(len(log), [(w.category, str(w.message), w.lineno) for w in log][-1], log[2].message.args, log[0].category.__name__)
with warnings.catch_warnings():
    warnings.simplefilter("error")
    try: warn("raised")
    except UserWarning as e: print("caught", e)
with warnings.catch_warnings(action="ignore"): warn("silent")
warnings.filterwarnings("ignore", message="hid.*", category=UserWarning)
warn("hidden"); warn("HID too"); warn("seen")
warnings.warn_explicit("expl", UserWarning, "f.py", 7)
print(warnings.WarningMessage("m", UserWarning, "a.py", 3, None, "  code "))
try: warn("x", int)
except TypeError as e: print(e)
try: warnings.simplefilter("no")
except ValueError as e: print(e)
@warnings.deprecated("use g")
def f(a): return a * 2
with catch_warnings(record=True) as log: print(f(3), f.__deprecated__, f.__name__, str(log[0].message))
f.__mine__ = 4
print(f.__mine__)
def show(message, category, filename, lineno, file=None, line=None): print("SHOW", message, category.__name__, lineno)
warnings.showwarning = show
warn("mine")
with catch_warnings(record=True) as log: warn("rec")
print(len(log)); warn("mine2")
for a in ("once", "module"):
    warnings.resetwarnings(); warnings.simplefilter(a); print(len(warnings.filters), warnings.filters[0][0])
    for i in range(2):
        warn("o" + a); warn("o" + a)

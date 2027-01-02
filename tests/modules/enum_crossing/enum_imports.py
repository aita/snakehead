# SPDX-License-Identifier: MIT
# snakehead: mode=python
import sub.base
import sub.base as b
from sub import base
from sub.base import Mode as M, Size
print(sub.base.Mode.ON is b.Mode.ON, base.Mode.ON is M.ON, b.Size.M + 1, M.ON.flip() is sub.base.Mode.OFF, M.__name__, M.ON)
def f():
    from sub.base import Mode
    import sub.mid
    return Mode.ON is M.ON, sub.mid.make().mode is M.ON
print(f())

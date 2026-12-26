# SPDX-License-Identifier: MIT
# Typed code calls the attribute that dynamic code has set over a method, as CPython does.
import dyn
def use(a: dyn.A) -> None:
    print(a.run())
class T(dyn.A):
    def more(self) -> str: return self.run()
a = dyn.A()
use(a)
dyn.patch(a)
use(a)
t = T(); dyn.patch(t); print(t.more(), t.run())

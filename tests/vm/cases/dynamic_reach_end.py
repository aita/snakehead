# SPDX-License-Identifier: MIT
# snakehead: dynamic
def f(a: int) -> str: pass
print(f(1))
def g(a) -> bool:
    if a: return True
print(g(1), g(0))
class C:
    def m(self) -> int:
        if self is None: return 1
print(C().m())

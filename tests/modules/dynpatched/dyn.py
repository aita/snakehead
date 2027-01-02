# SPDX-License-Identifier: MIT
# snakehead: mode=python
class A:
    def run(self) -> str: return "method"
    def text(self): return "t"
def patch(a): a.run = lambda: "patched"; return a
def make(): return A()

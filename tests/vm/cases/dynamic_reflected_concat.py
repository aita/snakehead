# SPDX-License-Identifier: MIT
# snakehead: mode=python
class R:
    def __radd__(self, o): return ("r", o)
    def __rmul__(self, o): return ("m", o)
class P: pass
for a in ["s", b"b", [1], (1,), 1, 2.5]:
    for op in ("+", "*"):
        for b in (R(), P()):
            try: print(a + b if op == "+" else a * b)
            except TypeError as e: print(e)

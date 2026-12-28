# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class Keep:
    def __init__(self):
        self.v = 0
def risky(k):
    if k == 0:
        raise ValueError("text", 5, [1])
    if k == 1:
        raise KeyError(7)
    if k == 2:
        raise OSError(2, "nope")
    return k
keep = Keep()
for k in range(4):
    try:
        keep.v = risky(k)
    except (ValueError, KeyError, OSError) as e:
        keep.v = e.args[0]
        print(type(e).__name__, e.args, str(e))
    print(keep.v, keep.v * 2)

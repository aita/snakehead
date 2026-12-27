# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class A:
    kind = "a"
class B(A):
    kind = "b"
    def only_b(self):
        return 1
def tell(x):
    out = []
    if isinstance(x, int):
        out.append("int")
    if isinstance(x, bool):
        out.append("bool")
    if type(x) is int:
        out.append("exactly int")
    if type(x) == float:
        out.append("exactly float")
    if isinstance(x, (int, float)) and not isinstance(x, bool):
        out.append("number " + str(x + 1))
    if isinstance(x, A):
        out.append("A " + x.kind)
    if type(x) is A:
        out.append("exactly A")
    if hasattr(x, "only_b"):
        out.append("has only_b " + str(x.only_b()))
    if callable(x):
        out.append("callable")
    if x is None:
        out.append("None")
    try:
        out.append("len " + str(len(x)))
    except TypeError:
        out.append("no len")
    return out
for v in [1, True, 2.5, 2 ** 70, "s", None, A(), B(), A, tell, [1], (), {}, b"x", 0.0]:
    print(tell(v))
print(isinstance(True, int), type(True).__name__, type(B()).__name__, type(1) is type(2 ** 70), isinstance(1.0, int), isinstance(1, float))

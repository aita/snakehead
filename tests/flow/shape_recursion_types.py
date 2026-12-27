# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def depth(x):
    if isinstance(x, list):
        return 1 + max([depth(v) for v in x] + [0])
    return 0
def flat(x):
    if isinstance(x, (list, tuple)):
        out = []
        for v in x:
            out.extend(flat(v))
        return out
    return [x]
def show(x):
    if x is None:
        return "none"
    if isinstance(x, bool):
        return "bool"
    if isinstance(x, int):
        return "int" + str(x + 1)
    if isinstance(x, float):
        return "float" + str(x / 2)
    if isinstance(x, str):
        return "str" + x.upper()
    if isinstance(x, dict):
        return "dict" + ",".join(show(k) + ":" + show(v) for k, v in x.items())
    return type(x).__name__ + "[" + ",".join(show(v) for v in x) + "]"
data = [1, [2.5, ["a", None, [True, (1, 2)]]], {"k": [1], 2: {3.5: None}}, (), {1, 2}]
print(depth(data), flat([1, [2, (3, [4.5, "x"])], "yz"]), show(data))
def twice(f, x):
    return f(f(x))
print(twice(lambda v: v * 2, 3), twice(lambda v: v * 2, "ab"), twice(lambda v: [v], 1), twice(str, 1.5), twice(lambda v: v / 2, 9), twice(lambda v: not v, 0))

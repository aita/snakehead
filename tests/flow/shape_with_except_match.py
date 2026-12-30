# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class Res:
    def __init__(self, v):
        self.v = v
    def __enter__(self):
        return self.v
    def __exit__(self, t, e, tb):
        self.err = e
        return isinstance(e, KeyError)
class MyErr(Exception):
    def __init__(self, code, extra=None):
        super().__init__(code)
        self.code = code
        self.extra = extra
def run(v):
    out = []
    r = Res(v)
    with r as got:
        out.append(got * 2)
        if got == 2:
            raise KeyError(got)
    out.append(type(r.err).__name__)
    return out
print(run(1), run("a"), run(2), run(2.5), run([0]))
def fail(k):
    try:
        if k == 0:
            raise MyErr(1)
        if k == 1:
            raise MyErr("code", [2.5])
        if k == 2:
            raise ValueError(3.5, "x")
        return k
    except MyErr as e:
        return (e.code, e.extra, e.args)
    except ValueError as e:
        return e.args[0] * 2
print(fail(0), fail(1), fail(2), fail(3), fail("z"))
def kind(x):
    match x:
        case 0 | 1:
            return "small " + str(x + 1)
        case int():
            return "int " + str(x * 2)
        case float():
            return "float " + str(x / 2)
        case str() as s:
            return "str " + s.upper()
        case [a, b]:
            return "pair " + str(a) + str(b)
        case {"k": v}:
            return "dict " + str(v)
        case None:
            return "none"
        case _:
            return "other"
print([kind(v) for v in [0, True, 5, 2.5, "s", [1, "a"], (2.5, None), {"k": [1]}, None, {1}, 2 ** 70]])

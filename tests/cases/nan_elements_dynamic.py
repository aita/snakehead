# snakehead: dynamic
"""A nan is stored as no key and no element, and found nowhere, in dynamic code too
(docs/builtins.md, "Dicts and sets")."""

n = float("nan")
for x in [n, (1, n), 2.5]:
    d = {1.0: "one"}
    s = {1.0, 2.0}
    print(x in d, d.get(x, "none"), d.pop(x, "gone"), x in s, x in d.keys())
    s.discard(x)
    print(len(s), len(s & {1.0}))
    try:
        print(d[x])
    except KeyError as e:
        print("KeyError", e)
    try:
        s.remove(x)
    except KeyError as e:
        print("KeyError", e)


def store(x):
    d = {}
    for k in range(4):
        try:
            if k == 0:
                print(len({x, 1.0}))
            elif k == 1:
                print(len({x: 1}))
            elif k == 2:
                d[x] = 1
            else:
                print(d.setdefault(x, 2), len(d))
        except ValueError as e:
            print("ValueError:", e)


store(2.5)
store(n)
store((1, n))

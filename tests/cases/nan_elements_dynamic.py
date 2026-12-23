# snakehead: dynamic
"""A nan is no key and no element, in dynamic code too (docs/builtins.md, "Dicts and sets")."""

n = float("nan")
for x in [n, (1, n), 2.5]:
    try:
        print(len({x, 1.0}), len({x: 1}), hash(x) == hash(x))
    except ValueError as e:
        print("ValueError:", e)

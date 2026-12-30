"""A defaultdict whose factory sets the missing key itself: what it set stays, as in CPython 3.14."""
from collections import defaultdict

seen: list[defaultdict[str, int]] = []


def factory() -> int:
    seen[0]["k"] = 7
    return 1


d: defaultdict[str, int] = defaultdict(factory)
seen.append(d)
print(d["k"], d["other"], d["k"], dict(d))
d["n"] += 2
print(dict(d))

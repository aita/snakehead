# snakehead: mode=python
"""A set looked for in a set is the frozenset of its elements, by `in`, discard() and remove(), as in CPython; no other method takes one."""


def attempt(f, *args):
    try:
        return f(*args)
    except (TypeError, KeyError) as e:
        return type(e).__name__, str(e)


s = {frozenset([1]), frozenset([2, "a"]), frozenset(), 3}
print({1} in s, {"a", 2} in s, set() in s, {3} in s, {1, 2} not in s, {1} in frozenset(s), {1} in [{1}], {1} in ({1},))
print(s.discard({9}), len(s), s.discard({1}), len(s), s.remove(set()), len(s), attempt(s.remove, {1}), attempt(frozenset(s).__contains__, {2, "a"}))
print(attempt(s.add, {1}), attempt(lambda: {{1}}), attempt(lambda: [1] in s), attempt(lambda: {} in s), attempt(s.discard, []), attempt(lambda: {1: 2}[{1}]))
t = {1, 2}
print(t in {t.__class__, frozenset(t)}, t, frozenset([1, 2]) in s)


class Same:
    def __hash__(self):
        return hash(frozenset([5]))

    def __eq__(self, other):
        print("asked of", type(other).__name__)
        return isinstance(other, set)


print({5} in {Same()})
print(s)

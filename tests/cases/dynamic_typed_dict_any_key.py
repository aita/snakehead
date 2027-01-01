# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A dict whose keys are all strs, or all ints, asked for what only the run knows: its values keep their type, and the
key is looked up as what it is."""
class Same:
    """Equal to the str that it holds."""

    def __init__(self, name):
        self.name = name

    def __hash__(self):
        return hash(self.name)

    def __eq__(self, other):
        return self.name == other

    def __repr__(self):
        return f"Same({self.name})"


NAMES = {"red": [1.5], "blue": [2.5]}
COUNTS = {1: "one", 0: "zero", 10 ** 30: "big"}
GRID = {(0, 1): [1, 2], (1, 1): [3, 4]}


def name_of(key):
    return NAMES[key]


def count_of(key):
    return COUNTS[key]


def row_of(key):
    return GRID[key]


def tried(f, key):
    try:
        print(f(key), end=" ")
    except (KeyError, TypeError) as e:
        print(type(e).__name__, e, end=" ")


def made(log):
    log.append("dict")
    return NAMES


def key(log):
    log.append("key")
    return "none"


def main():
    given = {"color": "red", "count": 1, "rest": [Same("red"), 2.5], "call": name_of}
    color, count = given["color"], given["count"]
    row = NAMES[color]
    row[0] += 1.0
    print(NAMES, COUNTS[count])
    for k in [color, "none", "blue", 1, None, 2.5, [1], Same("red"), Same("x"), b"red", ("red",)]:
        tried(name_of, k)
    print()
    for k in [count, True, False, 1.0, 1.5, 10 ** 30, 1e30, "1", None, {}, 7, -1]:
        tried(count_of, k)
    print()
    for k in [(0, 1), (0, 2), "a", count]:
        tried(row_of, k)
    print()
    for k in [(0, 1), color]:
        try:
            r = row_of(k) if isinstance(k, tuple) else name_of(k)
            r[0] += 10
            r.append(7)
            print(r, GRID, NAMES)
        except KeyError as e:
            print(e)
    log = []
    try:
        made(log)[key(log) if count else color]
    except KeyError as e:
        print(log, e)


main()

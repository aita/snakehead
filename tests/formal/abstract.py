# Types and constructs the slice has no rules for, as abstract types and opaque parts, and the
# inference of what fills a set, a dict, nested containers and a generator.
from enum import Enum


class Color(Enum):
    RED = 1
    BLUE = 2


total: int = 0


def count(c: Color) -> int:
    global total
    total += c.value
    return total


def letters(words):
    seen = set()
    for w in words:
        for ch in w:
            seen.add(ch)
    return sorted(seen)


def by_size(words):
    groups = {}
    for w in words:
        n = len(w)
        if n in groups:
            groups[n].append(w)
        else:
            groups[n] = [w]
    return groups


def note(log, text):
    log.append(text)


def pairs(xs):
    for i, x in enumerate(xs):
        yield (x, i)


def longest(sizes):
    best = 0
    for k in sizes:
        if k > best:
            best = k
    return best


def main():
    print(count(Color.RED), count(Color.BLUE))
    print(letters(["ab", "bc"]))
    groups = by_size(["a", "bb", "cc"])
    print(groups[1], groups[2], longest(groups))
    log = []
    note(log, "x")
    print(log)
    table = {}
    for name, i in pairs(["p", "q"]):
        table[name] = i
    print(table["q"], len(table))


main()

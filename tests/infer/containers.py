"""Containers without hints: empty ones filled later, by append, by index, by a method, by a
loop; nested containers, tuples, comprehensions."""


def note(log, msg):
    log.append(msg)


def word_lengths(words):
    out = {}
    for w in words:
        out[w] = len(w)
    return out


def pairs(n):
    ps = []
    for i in range(n):
        ps.append((i, i * i))
    return ps


def grid(w, h):
    rows = []
    for y in range(h):
        row = []
        for x in range(w):
            row.append(x + y)
        rows.append(row)
    return rows


def unique(xs):
    seen = set()
    for x in xs:
        seen.add(x)
    return sorted(seen)


def group(words):
    groups = {}
    for w in words:
        key = w[0]
        if key in groups:
            groups[key].append(w)
        else:
            groups[key] = [w]
    return groups


def squares(n):
    return [i * i for i in range(n)]


def main():
    log = []
    note(log, "start")
    print(word_lengths(["a", "bb", "ccc"]))
    print(pairs(4))
    print(grid(3, 2))
    print(unique([3, 1, 3, 2, 1]))
    g = group(["apple", "avocado", "banana"])
    for k in g:
        print(k, g[k])
    print(squares(5))
    note(log, "end")
    print(log)
    total = 0
    for a, b in pairs(3):
        total += a + b
    print(total)


if __name__ == "__main__":
    main()

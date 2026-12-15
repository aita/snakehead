# SPDX-License-Identifier: MIT
def word_counts(text: str) -> dict[str, int]:
    counts: dict[str, int] = {}
    for w in text.split():
        w = w.lower().strip(".,")
        if w in counts:
            counts[w] += 1
        else:
            counts[w] = 1
    return counts


def main() -> None:
    counts = word_counts("The cat and the hat. The end, and more.")
    print(counts)
    print(len(counts), counts["the"], "cat" in counts, "dog" in counts)
    keys = sorted(counts.keys())
    print(keys)
    for k, v in counts.items():
        if v > 1:
            print(k, v)
    squares = {i: i * i for i in range(6)}
    print(squares, squares.get(3, -1), squares.get(9, -1))
    del squares[0]
    print(squares)
    xs = [5, 3, 8, 1, 9, 2]
    xs.sort()
    print(xs, sum(xs), min(xs), max(xs), xs[-1], xs[1:3])
    ys = [x * 2 for x in xs if x % 2 == 1]
    print(ys, 3 in xs, 4 not in xs)
    t = (1, "two", 3.0)
    a, b, c = t
    print(t, a, b, c, len(t))
    names = ["bob", "alice", "carol"]
    print(", ".join(sorted(names)), names.pop(), names)
    s = "hello world"
    print(s.upper(), s[0], s[-1], s[2:5], s.find("wor"), s.replace("l", "L"), s.startswith("he"))
    nested = [[1, 2], [3], []]
    print(nested, len(nested[0]))
    m: dict[str, list[int]] = {"a": [1], "b": []}
    m["b"].append(5)
    print(m)


main()

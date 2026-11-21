"""dict and set: literals, lookups (a missing key is a fault), membership,
methods, insertion-ordered iteration of dicts, sets iterated through sorted()."""


def word_counts(words: list[str]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for w in words:
        if w in counts:
            counts[w] += 1
        else:
            counts[w] = 1
    return counts


def main() -> None:
    counts = word_counts(["b", "a", "b", "c", "a", "b"])
    for word, n in counts.items():
        print(word, n)
    print(len(counts), counts["b"], counts.get("z", 0), "a" in counts, "z" not in counts)
    print(counts)
    total = 0
    for n in counts.values():
        total += n
    for k in counts:
        total += len(k)
    print("total", total)
    removed = counts.pop("a")
    counts.setdefault("d", 9)
    del counts["c"]
    print(removed, counts, counts.pop("q", -1))

    seen: set[int] = set()
    for x in [5, 3, 5, 1, 3, 8]:
        seen.add(x)
    seen.discard(8)
    seen.remove(1)
    odd = {1, 3, 5, 7}
    print(sorted(seen), sorted(seen | odd), sorted(seen & odd), sorted(odd - seen), 3 in seen, len(seen))
    squares = {1: 1, 2: 4, 3: 9}
    squares[4] = 16
    squares[2] = 0
    print(squares, bool(squares), not squares)
    empty: dict[int, int] = {}
    if not empty:
        print("empty")
    print(squares[10])


if __name__ == "__main__":
    main()

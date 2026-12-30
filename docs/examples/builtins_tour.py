def main() -> None:
    print(2**100)
    words = "the cat sat on the mat".split()
    counts: dict[str, int] = {}
    for word in words:
        counts[word] = counts.get(word, 0) + 1
    print(counts)
    print(sorted(set(words)))
    print(sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))[:2])
    print([(i, w.upper()) for i, w in enumerate(words) if w.endswith("at")])
    low, *rest = sorted(len(w) for w in words)
    print(low, rest, f"{sum(rest) / len(rest):.3f}")


if __name__ == "__main__":
    main()

# Dicts of int or str keys: displays, reads (KeyError), stores, `in`, len().
def counts(words: list[str]) -> dict[str, int]:
    d: dict[str, int] = {}
    for w in words:
        if w in d:
            d[w] = d[w] + 1
        else:
            d[w] = 1
    return d


def lookup(d: dict[int, str], k: int) -> str:
    if k not in d:
        return "?"
    return d[k]


def first(d: dict[str, int]) -> int:
    return d["a"]


def main() -> None:
    c = counts(["a", "b", "a"])
    print(c["a"], c["b"], len(c))
    t = {1: "one", 2: "two", 1: "uno"}
    print(lookup(t, 1), lookup(t, 3), len(t), first(c))

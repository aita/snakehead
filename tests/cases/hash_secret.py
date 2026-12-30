# What the secret of the hashes of strs and bytes may not change (docs/design/core-tables.md): equal texts have one
# hash however they are made, dicts keep the order of insertion, and numbers, None and tuples of them have fixed hashes.

TABLE: dict[str, int] = {"one": 1, "two": 2, "three": 3}
LETTERS = frozenset({"a", "b", "c"})


def same_text() -> None:
    for text in ["", "a", "key", "exactly8", "sixteen letters!", "a text of more than sixteen letters", "é", "漢字", "x😀"]:
        made = "".join([c for c in text])
        cut = ("<" + text + ">")[1:-1]
        print(hash(made) == hash(text), hash(cut) == hash(text), hash(text) == hash(text), {text: 1}[made], {text: 1}[cut], made in {cut})
        b = text.encode("utf-8")
        print(hash(bytes(list(b))) == hash(b), {b: 2}[(b"<" + b + b">")[1:-1]])
    print(hash(""), hash(b""), hash("ab") == hash(b"ab"))


def lengths() -> None:
    # keys of every length around a word and around two, that differ in one place
    d: dict[str, int] = {}
    e: dict[bytes, int] = {}
    for n in range(40):
        for at in range(n):
            k = "-" * at + "x" + "-" * (n - at - 1)
            d[k] = d.get(k, 0) + n * 100 + at
            e[k.encode()] = n * 100 + at
    print(len(d), len(e), sum(d.values()), sum(e.values()))
    print(all(d["-" * at + "x" + "-" * (n - at - 1)] == n * 100 + at for n in range(40) for at in range(n)))
    print(all(e[b"-" * at + b"x" + b"-" * (n - at - 1)] == n * 100 + at for n in range(40) for at in range(n)))
    print("-" * 7 in d, b"-" * 17 in e, "" in d, b"" in e)


def bytes_keys() -> None:
    d: dict[bytes, str] = {str(i).encode(): str(i) for i in range(30)}
    for i in range(0, 30, 3):
        del d[str(i).encode()]
    d[b"0"] = "again"
    print(d.pop(b"1"), d.pop(b"1", "gone"), d.setdefault(b"2", "no"), d.setdefault(b"new", "yes"), d.popitem())
    other = d.copy()
    other.update({b"7": "seven", b"last": "x"})
    print(list(d), list(other.items())[-3:], d == other, d | other == other)
    print({("a", 1): 2}["a", 1], {b"k": 1} == {b"k": 1})
    try:
        print(d[b"none"])
    except KeyError as err:
        print("KeyError", err)


def fixed() -> None:
    print(hash(7), hash(-1), hash(2**61), hash(0.5), hash(1.0) == hash(1), hash(True), hash((1, 2, 3)), hash((1.5, (2, True))))
    print({3, 1, 2, 10**20}, {(1, 2), (3, 4)}, frozenset([5, 40, 3]))


def made_before() -> None:
    print(TABLE, TABLE["two"], "three" in TABLE, sorted(LETTERS), "b" in LETTERS)
    print(sorted(frozenset({"x", "y", "z"}) | LETTERS), hash(("a", 1)) == hash(("ab"[:1], 1)), hash(frozenset(["b", "a"])) == hash(frozenset(["a", "b"])))


same_text()
lengths()
bytes_keys()
fixed()
made_before()

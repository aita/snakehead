# snakehead: mode=python
"""What the secret of the hashes of strs and bytes may not change in dynamic code (hash_secret.py)."""

table = {"one": 1, b"two": 2, 3: "three", None: 4}
for text in ["", "a", "exactly8", "a text of more than sixteen letters", "é漢😀"]:
    cut = ("<" + text + ">")[1:-1]
    b = text.encode()
    print(hash(cut) == hash(text), {text: 1}[cut], cut in {text, 1}, hash(b[:]) == hash(b), {b: 2, text: 3}[b"" + b])
print(table, table["o" + "ne"], table[b"tw" + b"o"], hash(""), hash(b""))
print(hash(7), hash(-1), hash(0.5), hash((1, 2.0, None)), hash(None), {3, 1, 2}, frozenset([(1, 2), 5]))
d = {}
for i in range(100):
    d["k" + str(i % 40)] = d.get("k" + str(i % 40), 0) + i
print(d, sorted({k[1:] for k in d}))
print(hash(("a", 1)) == hash(("ab"[:1], 1)), hash(frozenset("ab")) == hash(frozenset("ba")))

# snakehead: mode=python
# A str keeps its hash once something asked for it: what is made from it, or grows in its place, has its own.
import sys


def grown(n: int) -> str:
    s = "k"
    for i in range(n):
        s += str(i % 10)
        if hash(s) != hash("k" + "0123456789"[: i + 1]):
            print("wrong", i)
    return s


class Same:
    """Equal to a str and hashed as it is."""

    def __init__(self, text):
        self.text = text

    def __hash__(self):
        return hash(self.text)

    def __eq__(self, other):
        return isinstance(other, str) and other == self.text


def main() -> None:
    s = "alphabet"
    first = hash(s)
    print(first == hash(s), first == hash("alpha" + "bet"), hash(s[:5]) == hash("alpha"), hash(s[5:]) == hash("bet"))
    print(len(s), len(s[1:]), s[-1], len(""), hash("") == hash(s[:0]))
    print(grown(10))
    # one letter, none, and text past ASCII, whose length is kept and whose hash is not
    for t in ["", "a", "\x7f", "\x80", "é", "naïve", "日本語", "x" * 200, "é" * 200]:
        h = hash(t)
        print(len(t), h == hash(t), h == hash(t[:1] + t[1:]), t[-1:] == t[len(t) - 1 :] if t else True)
    d = {}
    for i, w in enumerate("one two three two one naïve naïve".split()):
        d[w] = d.get(w, 0) + i
    print(d)
    d[Same("two")] = 100   # (found by the str's hash, and its __eq__)
    print(d["two"], d[Same("one")], len(d), Same("naïve") in d, "tw" + "o" in d)
    print({"b", "a", "c"} == set("cab"), frozenset(["ab", "cd"]) == frozenset(["cd", "a" + "b"]))
    sys.stdout.flush()


main()

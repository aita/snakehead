"""The rewrites of the HIR in a program with threads (docs/design/hir-opt.md): a dict that threads
count in, comprehensions given to their consumers over shared lists, texts of shared fields."""

from threading import Lock, Thread

WORDS = ["a", "b", "c", "a", "b", "a"]
TOTALS: dict[str, int] = {}
TEXTS: dict[int, str] = {}
LOCK = Lock()


class Counter:
    def __init__(self) -> None:
        self.lock = Lock()
        self.seen: dict[str, int] = {}
        self.weights: dict[tuple[int, str], float] = {}
        self.step = 1
        self.name = "counter"

    def count(self, words: list[str]) -> None:
        for w in words:
            with self.lock:
                self.seen[w] = self.seen.get(w, 0) + 1
                self.seen[w] = self.seen.get(w, 0) + self.step
                if w not in self.seen:
                    self.seen[w] = 2
                else:
                    self.seen[w] += 2
            with LOCK:
                TOTALS[w] = TOTALS.get(w, 100) + 1
                self.weights[len(w), w] = self.weights.get((len(w), w), 0.5) + 0.25

    def shown(self) -> str:
        return self.name + ": " + str(self.step) + " " + str(sum(self.seen.values())) + "/" + self.name


def own(k: int, rounds: int) -> None:
    """Each thread its own key of the shared dict, which grows while the others look."""
    for i in range(rounds):
        n = i % 10
        with LOCK:
            TEXTS[k] = TEXTS.get(k, "<") + str(n) if i % 40 else "<" + str(k) + ">"
        for j in range(3):
            OWN[k * 1000 + i % 50 * 4 + j] = OWN.get(k * 1000 + i % 50 * 4 + j, 0) + j + 1


OWN: dict[int, int] = {}


def reads(c: Counter, out: list[int], k: int) -> None:
    for _ in range(200):
        out[k] = sum([len(w) for w in WORDS if w != "c"]) + max([len(w) * k for w in WORDS]) + len([c.step for _ in WORDS])
        assert sorted([w for w in WORDS])[0] == "a"
        assert c.shown().startswith("counter: 1 ")


def main() -> None:
    c = Counter()
    out = [0] * 4
    threads = [Thread(target=c.count, args=(WORDS * 100,)) for _ in range(4)]
    threads += [Thread(target=own, args=(k, 400)) for k in range(4)]
    threads += [Thread(target=reads, args=(c, out, k)) for k in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(sorted(c.seen.items()), sorted(TOTALS.items()), [c.weights[len(w), w] for w in ("a", "b", "c")])
    print(sorted(TEXTS.items()), len(OWN), sum(OWN.values()), out, c.shown())


if __name__ == "__main__":
    main()

"""Sets of ints changed at random, printed: the table's history shows in the order."""


class Rng:
    def __init__(self, seed: int) -> None:
        self.x = seed

    def below(self, n: int) -> int:
        self.x = (self.x * 1103515245 + 12345) % 2147483648
        return (self.x >> 8) % n


def digest(s: set[int]) -> int:
    h = 7
    for c in str(s):
        h = (h * 31 + ord(c)) % 1000000007
    return h


def run(seed: int, span: int, steps: int) -> None:
    r = Rng(seed)
    sets: list[set[int]] = [set(), set(), set(), set()]
    trace = 0
    for step in range(steps):
        i, j = r.below(4), r.below(4)
        a, b = sets[i], sets[j]
        op = r.below(16)
        v = r.below(span) * (1 if r.below(3) else -4099)
        if op < 5:
            a.add(v)
        elif op < 7:
            a.discard(v)
        elif op == 7:
            for k in range(r.below(40)):
                a.add(r.below(span))
        elif op == 8:
            for k in range(r.below(60)):
                a.discard(r.below(span))
        elif op == 9:
            sets[i] = a | b
        elif op == 10:
            sets[i] = a & b if r.below(4) == 0 else a - b
        elif op == 11:
            sets[i] = a ^ b
        elif op == 12:
            a |= b
        elif op == 13:
            if r.below(3) == 0:
                a &= b
            else:
                a ^= b
        elif op == 14:
            a -= b
        else:
            sets[i] = set(b) if r.below(2) else set(sorted(b))
        trace = (trace * 1000003 + digest(sets[i])) % 2147483647
        if step % 97 == 0:
            print(step, sets[i])
    print(seed, trace, [len(s) for s in sets])


def main() -> None:
    for seed in range(1, 5):
        run(seed, [12, 40, 300, 5000][seed % 4], 600)


main()

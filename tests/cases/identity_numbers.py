"""Objects by their identity through collections: as keys, and by id()."""


class P:
    def __init__(self, n: int) -> None:
        self.n = n


def main() -> None:
    ps = [P(i) for i in range(60000)]
    d = {p: p.n for p in ps}
    for r in range(3):
        ps = [p for p in ps if p.n % 3 != r]
        d = {p: d[p] for p in ps}
        ps += [P(-1 - i) for i in range(8000)]
        for p in ps:
            if p not in d:
                d[p] = p.n
        print(len(d), all(d[p] == p.n for p in ps))
    few = [id(p) for p in ps[:20]]
    junk = [[i] for i in range(60000)]
    print(
        few == [id(p) for p in ps[:20]],
        len(set(id(p) for p in ps)) == len(ps),
        len(junk),
    )


main()

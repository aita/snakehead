# SPDX-License-Identifier: MIT
# A key's own __hash__ and __eq__: each operation calls them as often as CPython (a table keeps
# the hashes, an object equals itself, __eq__ runs only for an equal hash), and one that raises
# leaves the dict as it was.
class Log:
    def __init__(self) -> None:
        self.hashes = 0
        self.eqs = 0
        self.fail_at = -1


LOG = Log()


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        LOG.eqs += 1
        return isinstance(other, Key) and self.n == other.n

    def __hash__(self) -> int:
        LOG.hashes += 1
        if LOG.hashes == LOG.fail_at:
            raise ValueError("hash")
        return self.n


def counts(what: str) -> None:
    print(what, LOG.hashes, LOG.eqs)
    LOG.hashes = 0
    LOG.eqs = 0


def main() -> None:
    d: dict[Key, int] = {}
    keys = [Key(i) for i in range(20)]
    for i in range(20):
        d[keys[i]] = i
    counts("inserted")
    print(d[keys[3]], keys[4] in d, d.get(Key(100)))
    counts("looked up")
    d[keys[2]] += 1
    counts("aug")
    del d[keys[5]]
    counts("del")
    print(d.pop(keys[6]), d.setdefault(keys[7], 0), d.setdefault(keys[6], 0))
    counts("pop, setdefault")
    c = d.copy()
    counts("copy")
    print(len(c))
    s = set(keys)
    counts("set")
    t = s | {Key(50)}
    counts("union")
    print(len(t), len(s & t), len(t - s))
    counts("ops")
    # a hash that raises
    LOG.hashes = 0
    LOG.fail_at = 7
    f: dict[Key, int] = {}
    for i in range(12):
        try:
            f[Key(i)] = i
        except ValueError as err:
            print(i, err)
    LOG.fail_at = -1
    print(len(f), [q.n for q in f])


main()

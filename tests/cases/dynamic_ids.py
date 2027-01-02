# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""id() of objects of every kind: one for an object as long as it lives, another for each that lives beside it."""


class Plain:
    pass


def function():
    pass


def objects():
    plain = Plain()
    return [plain, Plain(), [], [], {}, {}, {1}, (1, []), "text of its own" * 2, b"bytes" * 3, bytearray(b"a"), range(3), function, Plain,
            plain.__class__, ValueError("x"), 1 << 200, 2.5, frozenset([1]), (i for i in [])]


def main():
    held = objects()
    ids = [id(x) for x in held]
    print([id(x) for x in held] == ids, all([isinstance(i, int) and i > 0 for i in ids]), len(set(ids)) == len(held) - 1)
    print(id(held[13]) == id(held[14]) == id(Plain), id(None) == id(None), id(True) == id(True), id(True) == id(False))
    by_id = {id(x): n for n, x in enumerate(held)}
    print([by_id[id(x)] for x in held])
    held[2].append(5)
    held[4]["k"] = 1
    print(id(held[2]) == ids[2], id(held[4]) == ids[4], held[2] is held[3])
    f = id
    print(f(held[0]) == ids[0], list(map(id, held[:3])) == ids[:3])


main()

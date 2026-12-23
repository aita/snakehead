# SPDX-License-Identifier: MIT
# `in`, index(), count() and remove() on lists whose elements are lists, dicts, sets, tuples and
# Optionals holding them: compared item by item.
def main() -> None:
    a = [[1], [2, 3], [2, 3]]
    print([2, 3] in a, [9] in a, [1] not in a, a.index([2, 3]), a.count([2, 3]))
    a.remove([2, 3])
    print(a)
    d = [{1: 2}, {3: 4}]
    print({1: 2} in d, d.index({3: 4}), d.count({1: 3}))
    s = [{1}, {2}]
    print({2} in s)
    t = [(1, [2]), (3, [4])]
    print((1, [2]) in t, t.index((3, [4])), t.count((1, [5])))
    f = [[1.5], [2.0]]
    print([1.5] in f, [2.5] in f)
    o: list[list[str] | None] = [["a"], None]
    print(["a"] in o, None in o, ["b"] in o)
    n = [[[1]], [[2]]]
    print([[1]] in n, n.index([[2]]))
    b = [bytearray(b"a"), bytearray(b"b")]
    print(bytearray(b"b") in b, b.index(bytearray(b"b")), b.count(bytearray(b"a")))
    try:
        a.remove([7])
    except ValueError as e:
        print(e)


main()

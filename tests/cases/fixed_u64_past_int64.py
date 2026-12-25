"""A u64 past 2**63 looked up among ints is the int that it is: in a list, a dict and a set."""

from snakehead import i64, u8, u32, u64


def main() -> None:
    b = 2**63
    big = [b, 2**64 - 1, 5, -1]
    u = u64(2**63)
    m = u64(2**64 - 1)
    print(u in big, m in big, u64(5) in big, u64(6) in big, i64(-1) in big)
    print(int(u) == b, u == b, b == u, m == 2**64 - 1, u == 2**64, m != -1, m == -1)
    d = {b: 1, 2**64 - 1: 2, 5: 3, -1: 4}
    print(d.get(u, 0), d.get(m, 0), d.get(u64(5), 0), d.get(i64(-1), 0), u in d, m in d)
    print(d[u], d[m])
    s = {b, 2**64 - 1, -1}
    print(u in s, m in s, u64(1) in s, i64(-1) in s)
    us = [u, m, u64(1)]
    ds = {u: "a", m: "b"}
    ss = {u, m}
    print(big.index(b), big.count(-1), hash(u) == hash(b), hash(m) == hash(2**64 - 1))
    t = (b, -1)
    print(u > 5, u > -1, u < 2**64, m > 2**63, max(b, 5) == u, u8(255) == -1, u32(2**32 - 1) == -1, u32(2**32 - 1) in big)

    d[m] += 5
    del d[u]
    print(d, d.pop(m, 0), d.pop(m, 0), len(d))
    s.discard(u)
    s.remove(m)
    big.remove(u)
    print(s, big)
    for x in [u, m]:
        try:
            print(d[x])
        except KeyError as e:
            print("KeyError", e)
        try:
            print(big.index(x))
        except ValueError as e:
            print("ValueError", e)


main()

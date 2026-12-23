"""Results inside bounds whatever the arguments are: bytes, places, counts (docs/design/relations.md, section 2).
Every index here is proven but that of an xor, bounded by the sum of its operands only."""


def main() -> None:
    t = [0] * 256
    data = b"abc"
    ba = bytearray(b"xyz")
    s = "abc"
    for c in data:
        t[c] += 1
    for d in ba:
        t[d] += 1
    for i, e in enumerate(data):
        t[e] += i
    for i in range(len(data)):
        t[data[i]] += 1
        t[data[i] ^ ba[i]] += 1
    p = ba.pop()
    t[p] += 1
    u = [t[x] for x in data]
    n = s.count("a")
    k = s.find("b")
    w = [0] * 5
    if n < len(w):
        w[n] += 1
    if k + 1 < len(w):
        w[k + 1] += 1
    m = u.index(2) if 2 in u else 0
    if m < len(w):
        w[m] += 1
    b = m.bit_length()
    if b < len(w):
        w[b] += 1
    q = u.count(2)
    if q < len(w):
        w[q] += 1
    z = data.find(b"b")
    if z + 1 < len(w):
        w[z + 1] += 1
    g = data[1:]
    t[g[0]] += 1
    o = ord("a")
    if o < len(t):
        t[o] += 1
    r = data[0]
    r2 = r & 15
    w2 = [0] * 16
    w2[r2] += 1
    flag = len(data) > 2
    w[int(flag)] += 1
    print(sum(t), w, u, w2)


main()

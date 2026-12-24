# SPDX-License-Identifier: MIT
"""Random operations on list, dict and set (tests/model_test.py): aliases, changes during a walk,
sizes about the tables' limits, sorts by keys that raise, keys whose hashes collide."""

from rng import Rng, steps


class Key:
    """Equal by its value; its hash takes few values, so that many collide."""

    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Key) and self.n == other.n

    def __hash__(self) -> int:
        return self.n % 4

    def __repr__(self) -> str:
        return f"K{self.n}"


class State:
    def __init__(self) -> None:
        self.xs: list[list[int]] = [[], [1, 2, 3], [5, 4, 3, 2, 1]]
        self.ss: list[list[str]] = [["b", "a"], []]
        self.d: dict[int, int] = {}
        self.t: dict[str, list[int]] = {}
        self.k: dict[Key, int] = {}
        self.s: list[set[int]] = [set(), {1, 2, 3}, set()]
        self.names: set[str] = set()
        self.keys: set[Key] = set()


def bound(r: Rng, n: int) -> int:
    return -(2**65) if r.chance(3) else r.between(-n - 3, n + 3)


def show(xs: list[int]) -> str:
    if len(xs) <= 60:
        return str(xs)
    return f"{xs[:20]}..{len(xs)}..{xs[-20:]} {sum(xs)}"


def shown(s: set[int]) -> str:
    return show(sorted(s))


def on_list(r: Rng, st: State) -> str:
    i = r.below(3)
    xs = st.xs[i]
    n = len(xs)
    if n > 2000:
        del xs[r.below(40):]
    op = r.below(40)
    v = r.between(-9, 30)
    lo = bound(r, n)
    hi = bound(r, n)
    k = r.between(-3, 3)
    ys = st.xs[r.below(3)]
    if op < 5:
        xs.append(v)
    elif op == 5:
        xs.insert(r.between(-n - 2, n + 2), v)
    elif op == 6:
        return f"pop {xs.pop()} {show(xs)}"
    elif op == 7:
        return f"pop {xs.pop(r.between(-n - 1, n))} {show(xs)}"
    elif op == 8:
        xs.remove(v)
    elif op == 9:
        return f"index {xs.index(v)} {xs.count(v)}"
    elif op == 10:
        xs[lo:hi] = ys
    elif op == 11:
        xs[lo:hi:k] = ys
    elif op == 12:
        del xs[lo:hi]
    elif op == 13:
        del xs[lo:hi:k]
    elif op == 14:
        xs.extend(ys)
    elif op == 15:
        xs += ys
    elif op == 16:
        xs *= r.between(-1, 3)
    elif op == 17:
        st.xs[i] = xs + ys
    elif op == 18:
        st.xs[i] = xs[lo:hi:k]
    elif op == 19:
        xs.reverse()
    elif op == 20:
        xs.sort(reverse=r.chance(50))
    elif op == 21:
        m = r.between(1, 5)
        xs.sort(key=lambda x: x % m, reverse=r.chance(50))
    elif op == 22:
        m = r.between(-9, 30)
        try:
            xs.sort(key=lambda x: 10 // (x - m))
        except ZeroDivisionError as e:
            return f"key raised {e} {show(xs)}"
    elif op == 23:
        seen = 0
        for x in xs:   # changed while it is walked
            seen = seen * 7 + x & 0xFFFFFF
            if x % 3 == 0 and len(xs) < 300:
                xs.append(x + 1)
            elif x % 5 == 0:
                xs.pop(0)
        return f"walk {seen} {show(xs)}"
    elif op == 24:
        seen = 0
        for x in reversed(xs):
            seen = seen * 7 + x & 0xFFFFFF
            if x % 2 == 0 and xs:
                xs.pop()
        return f"walk back {seen} {show(xs)}"
    elif op == 25:
        st.xs[(i + 1) % 3] = xs
        return "alias"
    elif op == 26:
        return f"compare {xs == ys} {xs < ys} {xs >= ys} {v in xs} {bool(xs)}"
    elif op == 27:
        xs[r.between(-n - 1, n)] = v
    elif op == 28:
        xs[r.between(-n - 1, n)] += v
    elif op == 29:
        del xs[r.between(-n - 1, n)]
    elif op == 30:
        return f"minmax {min(xs)} {max(xs)} {sum(xs)} {max(xs, key=lambda x: x % 7)} {min(xs, key=lambda x: -x % 5)}"
    elif op == 31:
        return f"zip {[a * b for a, b in zip(xs, ys)][:30]} {[(j, a) for j, a in enumerate(xs[:9], v)]}"
    elif op == 32:
        a, b, rest = xs[0], xs[1], xs[2:]
        return f"unpack {a} {b} {show(rest)}"
    elif op == 33:
        c = xs.copy()
        xs.clear()
        c.append(v)
        st.xs[i] = c
    elif op == 34:
        st.xs[i] = [r.between(-9, 60) for _ in range(r.below(150))]
    elif op == 35:
        st.xs[i] = sorted(xs, key=lambda x: (x % 4, -x))
    elif op == 36:
        ps = [(x % 5, str(x)) for x in xs]
        ps.sort(reverse=True)
        return f"pairs {ps[:20]}"
    else:
        xs[len(xs):] = [v, v + 1]
    return f"l{op} {show(st.xs[i])}"


def on_dict(r: Rng, st: State) -> str:
    d = st.d
    op = r.below(24)
    k = r.between(-20, 100) if r.chance(80) else r.between(-1, 1) * 2 ** r.between(28, 70)
    v = r.below(100)
    if op < 6:
        d[k] = v
    elif op == 6:
        del d[k]
    elif op == 7:
        return f"get {d.get(k)} {d.get(k, -1)} {k in d} {len(d)}"
    elif op == 8:
        return f"pop {d.pop(k, -5)} {list(d.items())[-5:]}"
    elif op == 9:
        return f"pop {d.pop(k)}"
    elif op == 10:
        return f"setdefault {d.setdefault(k, v)} {len(d)}"
    elif op == 11:
        d[k] += v
    elif op == 12:
        for j in range(r.below(60)):
            d[k + j] = j
    elif op == 13:
        for j in range(r.below(60)):
            d.pop(k + j, 0)
    elif op == 14:
        d.update({a: a for a in st.xs[r.below(3)]})
    elif op == 15:
        try:
            for a in d:
                if a % 4 == 0:
                    d[a + 1000] = 1
                elif a % 7 == 0:
                    d[a] = 5
        except RuntimeError as e:
            return f"changed {e} {len(d)}"
    elif op == 16:
        try:
            for a, b in d.items():
                if b % 9 == 0:
                    del d[a]
        except RuntimeError as e:
            return f"deleted {e} {len(d)}"
    elif op == 17:
        return f"values {sum(d.values())} {[a for a in reversed(list(d))][:9]} {sorted(d)[:9]}"
    elif op == 18:
        st.d = {a: b for a, b in sorted(d.items(), key=lambda p: (p[1], p[0]))}
    elif op == 19:
        c = d.copy()
        c[k] = v
        return f"copy {c == d} {len(c)} {d == st.d}"
    elif op == 20:
        for a in list(d):
            if a > 40:
                del d[a]
    elif op == 21 and r.chance(30):
        d.clear()
    elif op == 22:
        return f"keys {list(d.keys())[-4:]} {len(d)}"
    elif op == 23:
        st.d = d | {v: k}
    return f"d{op} {str(st.d)[:600]} {len(st.d)}"


def on_set(r: Rng, st: State) -> str:
    i = r.below(3)
    s = st.s[i]
    t = st.s[r.below(3)]
    v = r.between(0, 60) if r.chance(80) else r.below(2**32)
    op = r.below(22)
    if op < 5:
        s.add(v)
    elif op == 5:
        s.discard(v)
    elif op == 6:
        s.remove(v)
    elif op == 7:
        st.s[i] = s | t
    elif op == 8:
        st.s[i] = s & t
    elif op == 9:
        st.s[i] = s - t
    elif op == 10:
        st.s[i] = s ^ t
    elif op == 11:
        s |= t
    elif op == 12:
        s &= t
    elif op == 13:
        s -= t
    elif op == 14:
        s ^= t
    elif op == 15:
        return f"compare {s == t} {len(s & t)} {v in s} {len(s)}"
    elif op == 16:
        for a in range(v % 100, v % 100 + r.below(70)):
            s.add(a)
    elif op == 17:
        for a in range(v % 100, v % 100 + r.below(70)):
            s.discard(a)
    elif op == 18:
        for a in sorted(s):
            if a % 5 == 0:
                s.add(a + 1000)
    elif op == 19:
        return f"disjoint {len(s - t)} {len(s | t)}"
    elif op == 20:
        s |= set(st.xs[r.below(3)][:50])
    else:
        st.s[i] = set(st.xs[r.below(3)])
    return f"s{op} {shown(st.s[i])}"


def on_other(r: Rng, st: State) -> str:
    op = r.below(16)
    n = r.below(40)
    w = "né"[r.below(2)] + str(r.below(12))
    key = Key(n)
    ws = st.ss[r.below(2)]
    if op < 3:
        st.k[key] = n
    elif op == 3:
        return f"del {st.k.pop(key)} {st.k}"
    elif op == 4:
        st.keys.add(key)
    elif op == 5:
        st.keys.discard(key)
    elif op == 6:
        return f"in {key in st.keys} {key in st.k} {st.k.get(key)} {len(st.keys)} {[Key(j) in st.keys for j in range(40)]}"
    elif op == 7:
        st.t.setdefault(w, []).append(n)
    elif op == 8:
        st.t[w] = st.xs[r.below(3)][:5]
    elif op == 9:
        st.t[w].extend([n, n])
    elif op == 10:
        ws.append(w)
        ws.append(w * (n % 3))
    elif op == 11:
        ws.sort(key=lambda x: x[1])
    elif op == 12:
        ws.sort()
    elif op == 13:
        st.names ^= set(ws)
        return f"names {sorted(st.names)}"
    elif op == 14:
        ws.sort(key=len, reverse=True)
    else:
        ws[:] = ws[-9:]
        return f"joined {'-'.join(ws)!r} {st.t.get(w)}"
    if len(ws) > 60:
        ws[:] = ws[3:40:2]
    return f"o{op} {st.k} {st.t} {ws}"[:900]


def main() -> None:
    seed, order = steps()
    st = State()
    for n in order:
        r = Rng(seed, n)
        try:
            k = r.below(10)
            if k < 4:
                line = on_list(r, st)
            elif k < 6:
                line = on_dict(r, st)
            elif k < 8:
                line = on_set(r, st)
            else:
                line = on_other(r, st)
        except KeyError as e:
            line = f"KeyError: {str(e) if not isinstance(e.args[0], Key) else 'a Key'}"   # (its __repr__: docs)
        except (ValueError, IndexError) as e:
            line = f"{type(e).__name__}: {e}"
        print(n, line)


main()

# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A typed module's value classes in dynamic code: held, read, made, compared, copied, given back to typed code
import copy

import vbm


def main():
    ds = [vbm.deep, vbm.pt, vbm.maybe, vbm.total, vbm.either]
    d = ds[0](7)
    print(d, d.s, d.s.on, d.p.y, d.s.mid, d.s.size(), d.p.norm() > 5, d.f)
    p = ds[1](4)
    print(p, p.x, p[1], p + (1,), p._replace(y=8), [q.y for q in vbm.pts()], p.add(p), p == (4, 0), hash(p) == hash((4, 0)))
    print(ds[2](0), ds[2](3), ds[3]([p, vbm.Pt(9)], p, ds[2](5)), ds[3]([], vbm.Pt(0, 6)), ds[4](p), ds[4](3))
    ks = [vbm.Pt, vbm.Span, vbm.Deep]
    s = ks[1](1, hi=9)
    print(s, ks[1](1, 2, False), ks[2](s, ks[0](1), 1.5), type(s).__name__, isinstance(s, vbm.Span), isinstance(s, vbm.Pt), type(s) is vbm.Span)
    print({s: 1}[ks[1](1, 9)], s == ks[1](1, 9), s != ks[1](1, 8), len({p, p, ks[0](4)}), ks[2](s, p, 1.0) < ks[2](s, p, 2.0))
    print(copy.copy(s), copy.deepcopy([d, p]), copy.copy(d) == d)
    for o, n in ((s, "lo"), (p, "x"), (d, "s")):
        try:
            setattr(o, n, 1)
        except AttributeError as e:
            print(type(e).__name__, e)
    for f in (lambda: s.nope, lambda: ks[1](1)):
        try:
            print(f())
        except (AttributeError, TypeError) as e:
            print(type(e).__name__, e)
    xs = []
    for i in range(20000):
        xs.append(ks[2](ks[1](i, i + 10**20), ks[0](i, 10**30), float(i)))
        if len(xs) > 50:
            xs = xs[25:]
    print(len(xs), xs[-1], xs[0].p.y == 10**30)
    print("%s|%s" % p, f"{s!r:>40}", str(d) == repr(d))
    try:
        {}[p]
    except KeyError as e:
        print(e, e.args)
    print(vbm.held())


main()

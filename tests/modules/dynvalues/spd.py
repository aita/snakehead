# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code holds, reads and makes a typed module's NamedTuples, whose fields are all values
import spm


def use():
    fs = [spm.split, spm.pt]
    r = fs[0]("http://EX")
    print(r, r.scheme, r.netloc, r[0], r.path == "", r.geturl(), r.host, list(r), r == ("http", "EX", ""))
    a, b, c = r
    print(a, b, c, r._replace(path="/p"), r._asdict(), isinstance(r, tuple), len(r), hash(r) == hash(("http", "EX", "")))
    p = fs[1](4)
    print(p, p.x, p[1], p + (1,), p._replace(y=8), [q.y for q in spm.pts()])
    xs = [spm.split("a://b"), p]
    for v in xs:
        print(v, type(v).__name__, v[0], v._fields)
    print(xs[0].scheme, xs[1].x, {xs[1]: 1}[(4, 0)])
    k = [spm.Pt, spm.Split]
    print(k[0](1, 2), k[1]("s", "n").geturl())


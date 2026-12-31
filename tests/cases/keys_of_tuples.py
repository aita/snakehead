# Tuples as the keys of dicts and sets: of plain values, nested, of floats; and loops over items() that take the pair apart.
def plain() -> None:
    s = {(i, i * 7) for i in range(100)}
    print(sum(1 for i in range(200) if (i, i * 7) in s), (3, 22) in s, (3, 21) not in s, (-1, -2) in s)
    d = {(x, str(y)): x * y for x in range(-3, 4) for y in range(3)}
    print(d, d[(-1, "2")], d.get((9, "0")), d.get((-3, "1"), 5), d.get((9, "1"), 5))
    d[(-1, "2")] = 100
    d[(2**70, "big")] = 1
    d[(2**70, "big")] += 1
    d[(-(2**47), "edge")] = 3
    print(d[(-1, "2")], d[(2**70, "big")], d.get((-(2**47), "edge")), d.get((2**47, "edge")), len(d))
    deep = {((1, 2), (3, ("a", "z"))): 1, ((1, 2), (3, ("b", "z"))): 2}
    print(deep[((1, 2), (3, ("b", "z")))], ((1, 2), (3, ("c", "z"))) in deep)
    deeper = {((((((1,),),),),),): "x"}
    print(deeper[((((((1,),),),),),)], ((((((2,),),),),),) in deeper)
    order = {(3, 1.5), (1, 2.5), (2, 0.0), (0, -0.0), (5, 1e300)}
    print(sorted(order), (2, -0.0) in order)
    try:
        print(d[(77, "none")])
    except KeyError as e:
        print("KeyError", e)


def pairs() -> None:
    d = {i: i * i for i in range(12)}
    total = 0
    k = v = 0
    for k, v in d.items():
        if k == 3:
            continue
        if k == 9:
            break
        total += k * v
    else:
        print("no break")
    print(total, k, v)
    for k, v in d.items():
        d[k] = v + 1
    print(d)
    texts = {"a": 1.5, "b": -0.5}
    print([(k, v) for k, v in texts.items()], {v: k for k, v in texts.items()})
    for t in texts.items():
        x, y = t
        print(t, x, y)
    nested = {(1, 2): {"x": [1]}, (3, 4): {"y": [2, 3]}}
    for (p, q), inner in nested.items():
        for name, xs in inner.items():
            print(p, q, name, xs)
    try:
        for k, v in d.items():
            if k == 5:
                del d[k]
    except RuntimeError as e:
        print(e, k, v)
    try:
        for k, v in d.items():
            if k < 100:
                del d[k]
                d[k + 100] = v
    except RuntimeError as e:
        print(e, len(d))
    it = iter(d.items())
    first = next(it)
    print(first, len(list(it)))


plain()
pairs()

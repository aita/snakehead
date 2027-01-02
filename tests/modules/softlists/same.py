# snakehead: mode=python
import json
import lib


# What typed code does with a list, and one object for both (docs/design/list-item-types.md, 2)
def t(name, f):
    try:
        print(name, f())
    except TypeError as e:
        print(name, "TypeError")


def kept_or_not():
    xs = json.loads("[3, 1]")
    ys = lib.sort_back(xs)
    print(ys is xs, ys)
    t("after", lambda: xs.append("a"))
    print(ys, ys is xs)
    zs = json.loads("[3, 1]")
    print(lib.sort_back(lib.sort_back(zs)), len(lib.sort_back(zs)), [x for x in lib.sort_back(zs)])
    lib.sort_back(zs)
    t("after", lambda: zs.append("a"))
    k = lib.K()
    ws = json.loads("[3, 1]")
    k.lit(ws)
    t("item", lambda: ws.append("a"))
    ws = json.loads("[3, 1]")
    k.lam(ws)
    t("lambda", lambda: ws.append("a"))
    # (these two stay with typed code)
    ws = json.loads("[3, 1]")
    k.stays(ws)
    t("kept lambda", lambda: ws.append("a"))


def same_object():
    xs = json.loads("[1, 2, 3]")
    i = id(xs)
    lib.total(xs)
    print(id(xs) == i)
    lib.add(xs, 4)
    print(id(xs) == i, xs)
    s = lib.Stack(xs)
    print(id(xs) == i, id(s.items) == i, s.items is xs, xs is s.items)
    ys = lib.back(xs)
    print(ys is xs, id(ys) == i)
    xs.append(5)
    print(s.items, ys, len(xs))
    zs = json.loads("[1, 2]")
    j = id(zs)
    lib.add(zs, 7)
    zs.append("a")
    print(id(zs) == j, zs)
    zs = json.loads("[1, 2, 7]")
    j = id(zs)
    lib.add(zs, 8)
    for z in zs:
        pass
    print(id(zs) == j, zs)
    ws = [zs, zs]
    t = lib.Stack(zs)
    print(ws[0] is t.items, ws)


kept_or_not()
same_object()

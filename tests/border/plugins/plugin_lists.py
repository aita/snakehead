# snakehead: mode=python
import json
import plug_typed


def tried(name, f):
    try:
        print(name, f())
    except (TypeError, IndexError) as e:
        print(name, type(e).__name__, e)


def own_kept():
    xs = json.loads("[1, 2, 3]")
    plug_typed.keep(xs)
    plug_typed.more(4)
    return xs


def own_grown():
    xs = json.loads("[1, 2, 3]")
    plug_typed.grow(xs)
    return xs


def own_both(f):
    xs = json.loads("[1, 2]")
    ys = [xs, xs]
    plug_typed.keep(xs)
    f(ys)
    xs.append(9)
    plug_typed.more(10)
    return (xs, ys, xs is ys[0], plug_typed.last(), plug_typed.total(xs))


def loose_then(f):
    xs = json.loads("[1, 2]")
    plug_typed.grow(xs)
    f(xs)
    xs.append("loose")
    for x in xs:
        pass
    f(xs)
    return xs


def touch(xs):
    return (len(xs), xs[0], [x for x in xs], xs == [1, 2, 3], str(xs))


def add(xs, v):
    xs.append(v)
    return len(xs)


def took(xs):
    return plug_typed.total(xs)


def grows(xs):
    plug_typed.grow(xs)
    return xs


def keeps(xs):
    plug_typed.keep(xs)
    plug_typed.more(77)
    return xs


def exports():
    return (own_kept, own_grown, own_both, loose_then, touch, add, took, grows, keeps, tried, same_kept, typed_any, nest)


def same_kept(xs):
    plug_typed.keep(xs)
    return (plug_typed.last() is xs, xs is plug_typed.last(), plug_typed.last() == xs)


def typed_any(xs):
    plug_typed.any_add(xs)
    return xs


def nest(xs):
    plug_typed.keep2(xs)
    plug_typed.more2()
    return xs

# SPDX-License-Identifier: MIT
import app


def test_given_to_field():
    n = app.Node(1)
    mine = ['q']
    n.names = mine
    assert mine[0] == 'q'


def test_seen():
    n = app.Node(1)
    mine = ['q']
    n.names = mine
    n.name('r')
    assert mine == ['q', 'r']


def test_not_seen():
    n = app.Node(1)
    mine = ['q']
    n.names = mine
    n.name('r')
    assert mine == ['q']


def test_of_the_field():
    n = app.Node(1)
    mine = ['q']
    n.names = mine
    n.name('r')
    assert n.names == ['q', 'r']


def test_changed_by_test():
    xs = [1]
    ys = app.keep(xs)
    ys.append(2)
    assert xs == [1]


def test_changed_after():
    xs = [1]
    ys = app.keep(xs)
    xs.append(2)
    assert ys == [1]


def test_changed_by_call():
    xs = [1]
    app.add_one(xs)
    assert xs == [1]


def test_inside():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    assert ns == [['a']]


def test_inner():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    assert ns[0] == ['a']


def test_in_dict():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    d = {'k': xs}
    assert repr(d) == "{'k': [1.0]}"


def test_length():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    assert len(xs) == 1


def test_loop():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    assert [x for x in xs] == [1.0]


def test_unpacked():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    [y] = xs
    assert y == 1.0


def test_sum():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    assert sum(xs) == 1.0


def test_text():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    assert f'{xs}' == '[1.0]'


def test_slice():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    assert not xs[1:]


def test_sorted():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    assert sorted(xs) == [1.0]


def test_undone():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    g.undo()
    assert xs == [1.0] and ns == [['a']]


def test_typed_side():
    xs = [1.0]
    ns = [['a']]
    g = app.Bag(xs, ns)
    g.grow()
    assert g.xs == [1.0, 1.0] and g.names == [['a', 'z']]


def test_kept_twice():
    xs = [1.0]
    a = app.Bag(xs, [["a"]])
    b = app.Bag(xs, [["a"]])
    a.grow()
    assert len(b.xs) == 1


def test_kept_twice_seen():
    xs = [1.0]
    a = app.Bag(xs, [["a"]])
    b = app.Bag(xs, [["a"]])
    a.grow()
    assert len(b.xs) == 2


def test_kept_twice_unchanged():
    names = ["a"]
    a = app.Tagged("x", names)
    b = app.Tagged("y", names)
    assert a.tags == ["a"] and b.tags == ["a"]


def test_loop_with_change():
    xs = [1.0]
    g = app.Bag(xs, [["a"]])
    n = 0
    for x in xs:
        n += 1
        if n < 3:
            g.grow()
    assert n == 1

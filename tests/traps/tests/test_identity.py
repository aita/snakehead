# SPDX-License-Identifier: MIT
import app


def test_list():
    xs = [1]
    assert app.keep(xs) is xs


def test_no_list():
    xs = [1]
    assert app.keep(xs) is not xs


def test_list_id():
    xs = [1]
    ys = app.keep(xs)
    assert id(xs) == id(ys)


def test_list_twice():
    xs = [1]
    assert app.keep(xs) is app.keep(xs)


def test_two_lists():
    xs = [1]
    ys = [1]
    assert app.keep(xs) is not app.keep(ys)


def test_optional():
    xs = [1]
    assert app.same_opt(xs) is xs


def test_inner_list():
    xs = [1.0]
    ns = [["a"]]
    g = app.Bag(xs, ns)
    assert g.names[0] is ns[0] and g.xs is xs


def test_no_inner_list():
    xs = [1.0]
    ns = [["a"]]
    g = app.Bag(xs, ns)
    assert g.names[0] is not ns[0]


def test_field_list():
    n = app.Node(1)
    assert n.kids is n.kids


def test_value():
    h = app.Holder()
    assert h.point is h.point


def test_no_value():
    h = app.Holder()
    assert h.point is not h.point


def test_value_given():
    p = app.Point(1, 2)
    assert app.same_point(p) is p


def test_no_value_given():
    p = app.Point(1, 2)
    assert app.same_point(p) is not p


def test_same_tuple():
    p = (1, "a")
    assert app.same_pair(p) is p


def test_no_tuple():
    p = (1, "a")
    assert app.same_pair(p) is not p


def test_equal_tuple():
    p = (1, "a")
    assert app.same_pair(p) == p


def test_object():
    b = app.Base(1)
    assert app.same_base(b) is b


def test_function():
    f = app.bump
    assert f is app.bump

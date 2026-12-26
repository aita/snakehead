# SPDX-License-Identifier: MIT
import app


def test_inherited():
    assert app.Base.kind == "base" and app.Sub.kind == "sub"


def test_of_object():
    assert app.Sub(1).kind == "sub" and app.Sub(1).show() == "sub1"


def test_missing():
    assert not hasattr(app.Base, "kind")


def test_list():
    assert app.Base.names == ["a", "b"] and app.Base.names is app.Base(1).names


def test_float():
    assert app.Base.size == 1.5


def test_tuple():
    assert app.Base.pair == (1, "x")


def test_counted():
    assert app.Base.seen == app.Base(1).seen - 1 and app.Sub.seen == app.Base.seen


def test_field():
    assert not hasattr(app.Base, "n")


def test_property():
    assert hasattr(app.Base, "twice")


def test_no_property():
    assert not hasattr(app.Base, "twice")


def test_methods():
    assert app.Base.show(app.Base(3)) == "base3" and hasattr(app.Base, "three") and hasattr(app.Base, "make")


def test_static_method():
    assert app.Base.three() == 3


def test_static_method_of_object():
    assert app.Base(1).three() == 3


def test_class_method():
    assert app.Base.make().n == 9


def test_set_on_class():
    app.Base.kind = "new"
    assert app.Base(1).show() == "new1"


def test_set_on_object():
    b = app.Base(1)
    b.kind = "own"
    assert b.show() == "own1"


def test_default():
    assert app.Item.n == 4 and app.Item.f == 1 and app.Conf.b == "b"


def test_factory_is_no_attribute():
    assert not hasattr(app.Item, "tags") and not hasattr(app.Item, "name")


def test_factory():
    i = app.Tagged("a")
    i.tags.append("x")
    assert i.tags == ["x"] and app.Tagged("b").tags == []


def test_factory_raises():
    try:
        app.Tagged("a")
    except TypeError:
        pass
    else:
        raise AssertionError


def test_factory_of_dict():
    assert app.Item("a").pos == {"a": 1}


def test_factory_given():
    assert app.Tagged("a", ["q"]).tags == ["q"] and app.Tagged("a", n=5).n == 5


def test_same_class():
    assert type(app.Base(1)) is app.Base and isinstance(app.Sub(1), app.Base)

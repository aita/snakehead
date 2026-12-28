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


def test_class_method_of_subclass():
    assert app.Square.named() == "Square!" and app.Shape.named(end="?") == "Shape?"


def test_class_method_of_wrong_class():
    assert app.Square.named() == "Shape!"


def test_class_method_arguments():
    try:
        app.Square.named(1, 2)
    except TypeError as e:
        assert str(e) == "Shape.named() takes from 1 to 2 positional arguments but 3 were given"
    else:
        raise AssertionError


def test_name_that_the_program_imports():
    assert app.ABC is not None and issubclass_of(app.Square(), app.Shape)


def issubclass_of(x, c):
    return isinstance(x, c)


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


def test_setattr():
    b = app.Base(1)
    setattr(b, "extra", 1)
    assert b.extra == 1


def test_setattr_raises():
    b = app.Base(1)
    try:
        setattr(b, "extra", 1)
        assert b.extra == 1
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_setattr_computed():
    b = app.Base(1)
    name = "ex" + "tra"
    setattr(b, name, 1)
    assert getattr(b, name) == 1


def test_setattr_computed_raises():
    b = app.Base(1)
    try:
        name = "ex" + "tra"
        setattr(b, name, 1)
        assert getattr(b, name) == 1
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_dict_item():
    b = app.Base(1)
    b.__dict__["extra"] = 1
    assert b.extra == 1


def test_dict_item_raises():
    b = app.Base(1)
    try:
        b.__dict__["extra"] = 1
        assert b.extra == 1
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_dict_update():
    b = app.Base(1)
    b.__dict__.update(extra=1)
    assert b.extra == 1


def test_dict_update_raises():
    b = app.Base(1)
    try:
        b.__dict__.update(extra=1)
        assert b.extra == 1
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_vars_item():
    b = app.Base(1)
    vars(b)["extra"] = 1
    assert b.extra == 1


def test_vars_item_raises():
    b = app.Base(1)
    try:
        vars(b)["extra"] = 1
        assert b.extra == 1
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_call_setattr():
    b = app.Base(1)
    b.__setattr__("extra", 1)
    assert b.extra == 1


def test_call_setattr_raises():
    b = app.Base(1)
    try:
        b.__setattr__("extra", 1)
        assert b.extra == 1
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_object_setattr():
    b = app.Base(1)
    object.__setattr__(b, "extra", 1)
    assert b.extra == 1


def test_object_setattr_raises():
    b = app.Base(1)
    try:
        object.__setattr__(b, "extra", 1)
        assert b.extra == 1
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_has_dict():
    b = app.Base(1)
    assert hasattr(b, "__dict__")


def test_has_dict_raises():
    b = app.Base(1)
    try:
        assert hasattr(b, "__dict__")
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_mro():
    b = app.Base(1)
    assert app.Base.__mro__[0] is app.Base


def test_mro_raises():
    b = app.Base(1)
    try:
        assert app.Base.__mro__[0] is app.Base
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_class_dict():
    b = app.Base(1)
    assert app.Base.__dict__["kind"] == "base"


def test_class_dict_raises():
    b = app.Base(1)
    try:
        assert app.Base.__dict__["kind"] == "base"
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_function_defaults():
    b = app.Base(1)
    assert app.double.__defaults__ is None


def test_function_defaults_raises():
    b = app.Base(1)
    try:
        assert app.double.__defaults__ is None
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_module_vars():
    b = app.Base(1)
    assert vars(app)["double"](1.0) == 2


def test_module_vars_raises():
    b = app.Base(1)
    try:
        assert vars(app)["double"](1.0) == 2
    except (AttributeError, TypeError):
        pass
    else:
        raise AssertionError


def test_dict_read():
    b = app.Base(1)
    assert b.__dict__["n"] == 1 and "kind" not in b.__dict__


def test_setattr_known():
    b = app.Base(1)
    setattr(b, "n", 7)
    assert b.n == 7


def test_getattr_default():
    b = app.Base(1)
    assert getattr(b, "zz", 5) == 5 and not hasattr(b, "zz")

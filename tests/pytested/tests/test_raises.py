# SPDX-License-Identifier: MIT
import app
import pytest
from pytest import raises


def test_value():
    with pytest.raises(app.ShopError) as e:
        app.Cart().add("a", -1.0)
    assert e.value.code == 4 and e.type is app.ShopError and e.typename == "ShopError"
    assert str(e.value) == "a price below 0: -1.0 (of a)"


def test_value_wrong():
    with pytest.raises(app.ShopError) as e:
        app.Cart().add("a", -1.0)
    assert e.value.code == 5


def test_none_raised():
    with pytest.raises(app.ShopError):
        app.Cart().add("a", 1.0)


def test_other_raised():
    with pytest.raises(app.ShopError):
        app.half(3)


def test_base():
    with raises(Exception):
        app.half(3)


def test_tuple():
    with raises((KeyError, ValueError)):
        app.half(3)


def test_tuple_wrong():
    with raises((KeyError, TypeError)):
        app.half(3)


def test_match():
    with raises(ValueError, match=r"^\d+ is odd$"):
        app.half(3)


def test_match_searches():
    with raises(ValueError, match="is"):
        app.half(3)


def test_match_wrong():
    with raises(ValueError, match="even"):
        app.half(3)


def test_match_method():
    with raises(ValueError) as e:
        app.half(3)
    assert e.match("odd")


def test_match_method_wrong():
    with raises(ValueError) as e:
        app.half(3)
    e.match("even")


def test_match_alone():
    with raises(match="odd"):
        app.half(3)


def test_call():
    e = raises(ValueError, app.half, 3)
    assert "odd" in str(e.value)


def test_call_wrong():
    raises(ValueError, app.half, 4)


def test_call_keyword():
    raises(ValueError, app.half, n=3)


def test_no_exception_type():
    with raises(TypeError):
        raises(5)


def test_nested():
    with raises(KeyError):
        with raises(ValueError):
            {}["a"]


def test_fail_is_no_exception():
    try:
        pytest.fail("no")
    except Exception:
        pass


def test_fail_is_caught_by_its_name():
    with raises(pytest.fail.Exception):
        pytest.fail("no")


def test_not_raised_is_no_exception():
    try:
        with raises(ValueError):
            pass
    except Exception:
        pass


def test_after():
    done = []
    with raises(ValueError):
        done.append(1)
        app.half(3)
        done.append(2)
    assert done == [1]


def test_info_inside():
    with raises(ValueError) as e:
        assert e.value is None
        app.half(3)

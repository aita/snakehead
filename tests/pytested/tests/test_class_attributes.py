# SPDX-License-Identifier: MIT
import app
import pytest


def test_first():
    assert app.Shop(3).price() == 6 and app.Shop.raised(1) == 3 and app.Shop.open().n == 1


def test_set():
    app.Shop.rate = 5
    assert app.Shop(3).price() == 15 and app.Shop.rate == 5 and app.Shop(1).rate == 5


def test_stays():
    assert app.Shop(3).price() == 15


def test_does_not_stay():
    assert app.Shop(3).price() == 6


def test_derived():
    assert app.Corner(3).price() == 15 and app.Corner.rate == 5 and app.Corner.raised(1) == 6


def test_added():
    app.Shop.rate += 1
    assert app.Shop.rate == 6


def test_text():
    app.Shop.title = "S"
    assert app.Shop(1).label() == "S:S" and app.Corner(1).label() == "S:corner"


def test_text_of_derived():
    app.Corner.title = "C"
    assert app.Corner(1).label() == "S:C" and app.Shop(1).label() == "S:S"


def test_text_wrong():
    app.Shop.title = "T"
    assert app.Corner(1).label() == "S:C"


def test_setattr():
    setattr(app.Shop, "rate", 7)
    assert app.Shop(1).price() == 7


def test_setattr_wrong():
    setattr(app.Shop, "rate", 8)
    assert app.Shop(1).price() == 7


def test_list():
    app.Shop.tags = ["b", "c"]
    assert app.Shop(1).words() == ["b", "c"]


def test_put_back():
    was = app.Shop.rate
    app.Shop.rate = 1
    try:
        assert app.Shop(4).price() == 4
    finally:
        app.Shop.rate = was
    assert app.Shop.rate == was


def test_parameter():
    raise pytest.fail.Exception("x")


def test_shadowed_in_derived():
    app.Corner.rate = 100
    assert app.Corner(1).price() == 100 and app.Shop.rate == 8


def test_new_name():
    app.Shop.other = 1
    assert app.Shop.other == 1


def test_by_another_name():
    c = app.Shop
    c.limit = 3.5
    assert app.Shop(1).limit == 3.5

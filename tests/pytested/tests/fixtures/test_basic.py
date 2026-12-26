# SPDX-License-Identifier: MIT
"""Fixtures of a file and of conftest.py files, each claim beside its negation"""
import app
import pytest
from parts import imported


@pytest.fixture
def cart():
    c = app.Cart()
    c.add("a", 1.5)
    return c


@pytest.fixture()
def full(cart):
    cart.add("b", 2.0)
    return cart


@pytest.fixture(name="short")
def _with_another_name():
    return "s"


@pytest.fixture
def twice(cart, full):
    return cart is full


@pytest.fixture
def with_default(cart, n=3):
    return n + len(cart.items)


def test_value(cart):
    assert cart.total() == 1.5


def test_value_not(cart):
    assert cart.total() == 2.5


def test_of_a_fixture(full, cart):
    assert full is cart and full.total() == 3.5


def test_new_for_each(full):
    assert len(full.items) == 2


def test_same_in_a_test(twice):
    assert twice


def test_default(with_default):
    assert with_default == 4


def test_name(short):
    assert short == "s"


def test_own_name(_with_another_name):
    pass


def test_overridden(name, greeting):
    assert name == "outer/fixtures" and greeting == "hello outer/fixtures"


def test_overridden_not(greeting):
    assert greeting == "hello outer"


def test_from_a_module(imported, brought):
    assert imported == brought == "imported"


def test_none(nothing_has_this_name):
    pass


def test_called():
    cart()


def test_called_caught():
    with pytest.raises(BaseException, match="called directly"):
        cart()


def test_keyword_only(*, cart):
    assert cart.total() == 1.5


def test_beside_a_default(cart, n=2):
    assert n == 2


@pytest.mark.parametrize("n", [1, 2])
def test_with_parameters(cart, n):
    assert len(cart.items) == n


@pytest.mark.parametrize("cart", ["mine", "yours"])
def test_parameter_over_fixture(cart):
    assert cart == "mine"


@pytest.mark.parametrize("name", ["mine", "yours"])
def test_parameter_for_a_fixture(greeting):
    assert greeting == "hello mine"

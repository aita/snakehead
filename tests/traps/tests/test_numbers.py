# SPDX-License-Identifier: MIT
import app


def test_int_for_float():
    assert app.double(2) == 4


def test_too_large():
    assert app.double(2**53 + 1) == 2**54


def test_large_that_fits():
    assert app.double(2**60) == 2**61


def test_too_large_in_list():
    assert app.mean([2**60 + 1]) == 2**60


def test_list_of_ints():
    xs = [1, 2]
    assert app.mean(xs) == 1.5 and xs == [1, 2]


def test_shown_as_float():
    assert repr(app.double(2)) == "4.0"


def test_bool_for_int():
    assert app.Base(True).n is not True

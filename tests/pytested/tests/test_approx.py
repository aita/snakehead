# SPDX-License-Identifier: MIT
import app
import pytest
from pytest import approx

INF = float("inf")
NAN = float("nan")


def test_float():
    assert 0.1 + 0.2 == approx(0.3)


def test_float_not_equal():
    assert 0.1 + 0.2 == 0.3


def test_reversed():
    assert approx(0.3) == 0.1 + 0.2


def test_far():
    assert 0.31 == approx(0.3)


def test_not():
    assert 0.31 != approx(0.3)


def test_not_wrong():
    assert 0.1 + 0.2 != approx(0.3)


def test_program():
    assert app.third(1.0) == approx(0.333333333)


def test_program_wrong():
    assert app.third(1.0) == approx(0.333)


def test_relative():
    assert app.third(1.0) == approx(0.333, rel=1e-2)


def test_absolute():
    assert 1.0001 == approx(1, abs=1e-3)


def test_absolute_alone():
    assert 1000000.5 == approx(1000000, abs=1e-3)


def test_absolute_and_relative():
    assert 1000000.5 == approx(1000000, abs=1e-3, rel=1e-6)


def test_zero():
    assert 1e-13 == approx(0.0)


def test_zero_far():
    assert 1e-11 == approx(0.0)


def test_int():
    assert 3 == approx(3) and 3.0000001 == approx(3)


def test_inf():
    assert INF == approx(INF) and -INF != approx(INF) and 1e308 != approx(INF)


def test_inf_wrong():
    assert 1e308 == approx(INF)


def test_nan():
    assert NAN == approx(NAN)


def test_nan_ok():
    assert NAN == approx(NAN, nan_ok=True)


def test_list():
    assert [0.1 + 0.2, 2] == approx([0.3, 2.0])


def test_list_wrong():
    assert [0.1 + 0.2, 2] == approx([0.3, 2.1])


def test_list_length():
    assert [0.3] == approx([0.3, 2.0])


def test_list_of_program():
    c = app.Cart()
    c.add("a", 0.1 + 0.2)
    assert c.prices() == approx([0.3])


def test_tuple():
    assert (0.1 + 0.2, 2) == approx((0.3, 2.0))


def test_dict():
    assert {"a": 0.1 + 0.2} == approx({"a": 0.3})


def test_dict_wrong():
    assert {"a": 0.1 + 0.2} == approx({"b": 0.3})


def test_nested():
    assert [[0.3]] == approx([[0.3]])


def test_none():
    assert [None, 0.1 + 0.2] == approx([None, 0.3])


def test_text():
    assert "a" == approx("a") and "a" != approx("b")


def test_bool():
    assert True == approx(True)  # noqa: E712


def test_bool_and_int():
    assert 1 == approx(True)


def test_int_and_bool():
    assert True == approx(1)  # noqa: E712


def test_truth():
    assert approx(1)


def test_order():
    assert approx(1) < 2


def test_negative():
    assert 1.0 == approx(1.5, abs=-1)


def test_set():
    assert {0.3} == approx({0.3})


def test_shown():
    assert repr(approx(0.3)) == "0.3 ± 3e-07" or repr(approx(0.3)) == "0.3 ± 3.0e-07"


@pytest.mark.parametrize("expected", [1.0, 5, True, [1.0], {"a": 1.0}, "x", None])
@pytest.mark.parametrize("which", ["rel", "abs"])
@pytest.mark.parametrize("tolerance", ["a", [1], True, -1])
def test_tolerance_of_another_type(expected, which, tolerance):
    said = ""
    try:
        said = repr(pytest.approx(expected, **{which: tolerance}))
    except TypeError as e:
        said = str(e)
    if tolerance == "a":
        assert said == f"{'relative' if which == 'rel' else 'absolute'} tolerance for a scalar value must be an int, float or Decimal, got str"
    elif tolerance == [1]:
        assert said.endswith("got list")
    elif which == "rel" and (expected is None or expected == "x"):
        assert said.startswith("expected value must support abs(...) when relative tolerance is used, got ")
    else:
        assert "tolerance" not in said


def test_tolerance_is_no_text():
    pytest.approx(1.0, abs="a")


def test_no_tolerance_of_nothing():
    pytest.approx([], abs="a")

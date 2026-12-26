# SPDX-License-Identifier: MIT
import sys

import app
import pytest
from pytest import mark

old = mark.skipif(sys.version_info < (3, 0), reason="old")
new = mark.skipif(sys.version_info >= (3, 0), reason="new")


@pytest.mark.skip
def test_skip():
    raise AssertionError


@pytest.mark.skip("why")
def test_skip_reason():
    raise AssertionError


@pytest.mark.skipif(True, reason="yes")
def test_skipif():
    raise AssertionError


@pytest.mark.skipif(False, reason="no")
def test_skipif_not():
    raise AssertionError


@old
def test_old():
    raise AssertionError


@new
def test_new():
    raise AssertionError


@mark.skipif(False, reason="no")
@mark.skipif(True, reason="yes")
def test_two_conditions():
    raise AssertionError


@mark.skipif(True)
def test_skipif_without_reason():
    pass


def test_skip_call():
    pytest.skip("now")
    raise AssertionError


def test_skip_call_later():
    assert app.half(2) == 2
    pytest.skip("now")


@mark.xfail
def test_xfail():
    raise AssertionError


@mark.xfail
def test_xfail_passes():
    pass


@mark.xfail(strict=True)
def test_xfail_strict():
    pass


@mark.xfail(strict=True, reason="known")
def test_xfail_strict_fails():
    raise AssertionError


@mark.xfail(raises=ValueError)
def test_xfail_raises():
    app.half(3)


@mark.xfail(raises=KeyError)
def test_xfail_raises_other():
    app.half(3)


@mark.xfail(raises=(KeyError, ValueError))
def test_xfail_raises_tuple():
    app.half(3)


@mark.xfail(False, reason="no")
def test_xfail_not():
    raise AssertionError


@mark.xfail(True, reason="yes")
def test_xfail_if():
    raise AssertionError


@mark.xfail(run=False)
def test_xfail_not_run():
    app.note("test_xfail_not_run")


def test_that_it_did_not_run():
    assert "test_xfail_not_run" not in app.log


def test_xfail_call():
    pytest.xfail("known")


def test_xfail_call_after():
    app.half(3)
    pytest.xfail("known")


def test_fail():
    pytest.fail("no")


@mark.xfail
def test_xfail_fail():
    pytest.fail("no")


@mark.xfail
def test_xfail_skip():
    pytest.skip("no")


@mark.xfail
@mark.skip
def test_xfail_and_skip():
    raise AssertionError


def test_returns():
    return 5


def test_returns_none():
    return None


@mark.xfail
def test_xfail_returns():
    return 5


def test_exits():
    sys.exit(0)


def test_interrupt_of_its_own():
    raise SystemExit(3)


class Outcome(BaseException):
    pass


def test_base_exception():
    raise Outcome

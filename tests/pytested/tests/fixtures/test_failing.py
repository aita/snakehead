# SPDX-License-Identifier: MIT
"""Fixtures that raise, skip, or do not end as they should"""
import pytest

count = []


@pytest.fixture
def raises():
    raise ValueError("early")


@pytest.fixture
def raises_late():
    yield 1
    raise ValueError("late")


@pytest.fixture(scope="module")
def raises_once():
    count.append(1)
    raise ValueError("once")


@pytest.fixture
def skips():
    pytest.skip("not today")


@pytest.fixture
def fails():
    pytest.fail("no")


@pytest.fixture
def expected():
    pytest.xfail("known")


@pytest.fixture
def two_yields():
    yield 1
    yield 2


@pytest.fixture
def no_yield():
    if count is None:
        yield 1


@pytest.fixture
def around(raises):
    yield 1


@pytest.fixture
def circle(square):
    return 1


@pytest.fixture
def square(circle):
    return 1


def test_raises(raises):
    pass


def test_raises_late(raises_late):
    assert raises_late == 1


def test_fails_and_late(raises_late):
    assert raises_late == 2


def test_both_late(raises_late, two_yields):
    pass


def test_once_a(raises_once):
    pass


def test_once_b(raises_once):
    pass


def test_once_count():
    assert count == [1]


def test_skips(skips):
    assert False


def test_skips_not(skips=1):
    assert False


def test_fail(fails):
    pass


def test_expected(expected):
    pass


def test_two_yields(two_yields):
    pass


def test_no_yield(no_yield):
    pass


def test_around(around):
    pass


def test_circle(circle):
    pass


@pytest.mark.xfail
def test_raises_expected(raises):
    pass


@pytest.mark.xfail(raises=KeyError)
def test_raises_another(raises):
    pass


@pytest.mark.xfail
def test_late_expected(raises_late):
    pass


@pytest.mark.skip
def test_skipped_before(raises):
    pass

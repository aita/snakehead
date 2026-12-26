# SPDX-License-Identifier: MIT
"""When fixtures are set up and left: the whole order is in `events` at the end"""
import pytest

mine = []


@pytest.fixture(scope="module")
def wide():
    mine.append("+wide")
    yield len(mine)
    mine.append("-wide")


@pytest.fixture(scope="class")
def middle(wide):
    mine.append("+middle")
    yield
    mine.append("-middle")


@pytest.fixture
def narrow(middle):
    mine.append("+narrow")
    yield
    mine.append("-narrow")


@pytest.fixture(autouse=True)
def last():
    mine.append("+last")
    yield
    mine.append("-last")


def test_first(narrow):
    assert mine == ["+wide", "+middle", "+last", "+narrow"]


def test_after(wide):
    assert wide == 1 and mine[4:] == ["-narrow", "-last", "-middle", "+last"]


class TestTwo:
    def test_a(self, middle, narrow):
        assert mine[8:] == ["-last", "+middle", "+last", "+narrow"]

    def test_b(self, narrow):
        assert mine.count("+middle") == 2 and mine.count("-middle") == 1

    def test_b_not(self, narrow):
        assert mine.count("+middle") == 3


class TestOther:
    def test_c(self, narrow):
        assert mine.count("+middle") == 3 and mine.count("+wide") == 1


def test_whole_order():
    assert "-wide" not in mine
    assert " ".join(mine[-7:]) == "+middle +last +narrow -narrow -last -middle +last"


def test_always_of_conftest(events):
    assert events[-1] == "always" and events[-2] == "always left"


@pytest.fixture
def too_wide(wide):
    return wide


@pytest.fixture(scope="module")
def wrong_scope(too_wide):
    return too_wide


def test_scope_mismatch(wrong_scope):
    pass


def test_scope_mismatch_expected():
    with pytest.raises(AssertionError):
        assert "wrong" in mine


@pytest.mark.usefixtures("narrow", "shop")
def test_used():
    assert mine[-1] == "+narrow"


@pytest.mark.usefixtures("narrow")
def test_used_not():
    assert mine[-1] == "+last"


@pytest.mark.usefixtures("no_such_fixture")
def test_used_missing():
    pass


@pytest.mark.usefixtures("narrow")
class TestUsed:
    def test_in_class(self):
        assert mine[-1] == "+narrow"

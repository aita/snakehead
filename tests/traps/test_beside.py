# SPDX-License-Identifier: MIT
import app


def testadd():
    assert app.double(1.0) == 3


def test():
    assert app.double(1.0) == 2


def _test_no():
    raise AssertionError


def testing_twice():
    assert app.double(1.0) == 2


test_lambda = lambda: None


def test_default(x=1):
    assert x == 1


class TestMade:
    def __init__(self):
        self.x = 1

    def test_x(self):
        raise AssertionError


class TestNothing:
    x = 1


class TestOff:
    __test__ = False

    def test_x(self):
        raise AssertionError


class Tests:
    def test_x(self):
        assert app.double(1.0) == 2


class Helper:
    def test_x(self):
        raise AssertionError


if app.double(1.0) == 2:

    def test_in_if():
        pass

else:

    def test_in_else():
        pass

# SPDX-License-Identifier: MIT
import app
import pytest


def setup_function(function):
    if function.__name__ == "test_fails":
        raise ValueError("setup")
    if function.__name__ == "test_skips":
        pytest.skip("setup")
    if function.__name__ == "test_known":
        raise ValueError("setup")


def teardown_function(function):
    if function.__name__ == "test_teardown_fails":
        raise ValueError("teardown")
    app.note("down " + function.__name__)


def test_ok():
    pass


def test_fails():
    app.note("test_fails")


def test_did_not_run():
    assert "test_fails" not in app.log and "down test_fails" not in app.log


def test_skips():
    raise AssertionError


@pytest.mark.xfail
def test_known():
    pass


def test_teardown_fails():
    pass


class TestMethod:
    def setup_method(self, method):
        assert method.__name__ == "test_right"

    def test_right(self):
        pass

    def test_wrong(self):
        pass


class TestClass:
    @classmethod
    def setup_class(cls):
        raise ValueError("class")

    def test_a(self):
        pass

    def test_b(self):
        pass


class TestClassTeardown:
    @classmethod
    def teardown_class(cls):
        raise ValueError("class")

    def test_a(self):
        pass

    def test_b(self):
        pass

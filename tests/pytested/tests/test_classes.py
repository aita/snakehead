# SPDX-License-Identifier: MIT
import app
import pytest


def setup_module(module):
    app.note("module " + module.__name__)


def teardown_module():
    app.note("end of module")


def setup_function(function):
    app.note("function " + function.__name__)


def teardown_function():
    app.note("end of function")


def test_module_was_set_up():
    assert app.log[-2:] == ["module test_classes", "function test_module_was_set_up"]


def test_module_was_set_up_once():
    assert app.log.count("module test_classes") == 1 and app.log[-2] == "end of function"


class TestOne:
    size = 3

    @classmethod
    def setup_class(cls):
        app.note("class")
        cls_seen.append(1)

    @classmethod
    def teardown_class(cls):
        app.note("end of class")

    def setup_method(self):
        app.note("method")
        self.cart = app.Cart()

    def teardown_method(self):
        app.note("end of method")

    def test_first(self):
        assert app.log[-2:] == ["class", "method"]
        self.cart.add("a", 1.0)

    def test_new_object(self):
        assert self.cart.total() == 0.0 and app.log[-2:] == ["end of method", "method"]

    def test_fails(self):
        assert self.cart.total() == 1.0

    def test_after_failure(self):
        assert app.log[-2:] == ["end of method", "method"] and len(cls_seen) == 1

    def helper(self):
        raise AssertionError

    @staticmethod
    def test_static():
        assert app.half(2) == 1

    def test_attribute(self):
        assert self.size == 3 and TestOne.size == 3

    @pytest.mark.parametrize("n", [2, 3])
    def test_parameters(self, n):
        assert app.half(n) == 1

    @pytest.mark.skip(reason="no")
    def test_skipped(self):
        raise AssertionError

    @pytest.mark.xfail
    def test_xfail(self):
        raise AssertionError


cls_seen = []


def test_class_was_left():
    assert app.log[-3:] == ["end of method", "end of class", "function test_class_was_left"]


class Base:
    def test_base(self):
        assert self.value() == 1

    def test_over(self):
        raise AssertionError

    def value(self):
        return 1


class TestDerived(Base):
    def test_own(self):
        assert self.value() == 2

    def test_over(self):
        pass

    def value(self):
        return 2


class TestOther(Base):
    pass


@pytest.mark.parametrize("n", [1, 2])
class TestMarked:
    def test_a(self, n):
        assert n == 1

    @pytest.mark.parametrize("m", ["x", "y"])
    def test_b(self, n, m):
        assert m == "x"


@pytest.mark.skip(reason="all")
class TestSkipped:
    def test_a(self):
        raise AssertionError


class TestWithMark:
    pytestmark = pytest.mark.xfail

    def test_a(self):
        raise AssertionError

    def test_b(self):
        pass


class TestOuter:
    class TestInner:
        def test_a(self):
            assert app.half(2) == 1

        def test_b(self):
            assert app.half(2) == 2

    def test_c(self):
        pass


class TestWithInit:
    def __init__(self):
        self.x = 1

    def test_a(self):
        raise AssertionError


class TestOff:
    __test__ = False

    def test_a(self):
        raise AssertionError


class NoTest:
    def test_a(self):
        raise AssertionError

# SPDX-License-Identifier: MIT
"""Fixtures that are methods, a base's too, and the functions around tests beside them"""
import pytest

order = []


@pytest.fixture(autouse=True)
def first():
    order.append("first")


def setup_module():
    order.append("setup_module")


def setup_function():
    order.append("setup_function")


@pytest.fixture(scope="module", autouse=True)
def of_module():
    order.append("of_module")


def test_order():
    assert order == ["setup_module", "of_module", "setup_function", "first"]


def test_order_not():
    assert order[-2:] == ["first", "setup_function"]


class TestMethods:
    n = 0

    @classmethod
    def setup_class(cls):
        cls.n = 1

    def setup_method(self):
        order.append("setup_method")
        self.m = 2

    @pytest.fixture
    def sum(self):
        return self.n + self.m

    @pytest.fixture(autouse=True)
    def put(self, sum):
        self.kept = sum
        yield
        order.append("put left")

    @pytest.fixture(scope="class")
    def shared(self):
        return []

    @pytest.fixture
    @staticmethod
    def still():
        return "still"

    def test_sum(self, sum):
        assert sum == 3 and self.kept == 3

    def test_sum_not(self, sum):
        assert sum == 4

    def test_order(self):
        assert order[-3:] == ["put left", "first", "setup_method"]

    def test_shared(self, shared):
        shared.append(1)
        assert shared == [1]

    def test_shared_again(self, shared):
        assert shared == [1]

    def test_still(self, still):
        assert still == "still"


class Base:
    @pytest.fixture
    def what(self):
        return "base"

    @pytest.fixture
    def who(self, what):
        return "I " + what

    def test_who(self, who):
        assert who == "I base"


class TestDerived(Base):
    @pytest.fixture
    def what(self, what="?"):
        return "derived"

    def test_who_is_derived(self, who):
        assert who == "I derived"


class TestAlso(Base):
    pass


class TestOverModule:
    @pytest.fixture
    def first(self, first):
        return [first, len(order)]

    def test_first(self, first):
        assert first[0] is None

    class TestInner:
        @pytest.fixture
        def inner(self, first):
            return first[1]

        def test_inner(self, inner):
            assert inner > 5


def test_method_is_not_here(who):
    pass

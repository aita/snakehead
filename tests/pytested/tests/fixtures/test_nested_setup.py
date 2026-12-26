# SPDX-License-Identifier: MIT
"""What the functions around the tests of a class do for a class in it"""

seen = []


class TestOuter:
    @classmethod
    def setup_class(cls):
        seen.append("outer class")

    @classmethod
    def teardown_class(cls):
        seen.append("outer class left")

    def setup_method(self):
        seen.append("outer method")

    class TestWithout:
        def test_has_no_setup_method(self):
            pass

    class TestWith:
        def setup_method(self):
            seen.append("inner method")

        def test_twice(self):
            assert seen[-3:] == ["outer class", "inner method", "inner method"]

    def test_own(self):
        assert seen[-3:] == ["outer class left", "outer class", "outer method"]

    class TestAfter:
        def setup_method(self):
            seen.append("inner method")

        def test_class_is_set_up(self):
            assert seen[-3:] == ["outer method", "inner method", "inner method"]


def test_left():
    assert seen[-1] == "outer class left" and seen.count("outer class") == 3


def test_left_not():
    assert seen.count("outer class") == 1

# SPDX-License-Identifier: MIT
"""What a teardown raises, by the marks of the test before it"""
import pytest


class TestTear:
    def teardown_method(self):
        raise ValueError("late")

    @pytest.mark.xfail
    def test_bad(self):
        assert False

    @pytest.mark.xfail
    def test_good(self):
        pass

    @pytest.mark.xfail(strict=True)
    def test_strict(self):
        pass

    @pytest.mark.xfail(raises=KeyError)
    def test_other(self):
        raise KeyError(1)

    @pytest.mark.xfail(raises=(KeyError, ValueError))
    def test_either(self):
        pass

    @pytest.mark.xfail(False, reason="no")
    def test_no_mark(self):
        pass

    @pytest.mark.xfail(run=False)
    def test_not_run(self):
        pass

    @pytest.mark.skip
    @pytest.mark.xfail
    def test_skipped(self):
        pass

    def test_plain(self):
        pass


class TestSkips:
    def teardown_method(self):
        pytest.skip("late")

    @pytest.mark.xfail
    def test_bad(self):
        assert False

    def test_good(self):
        pass


class TestFails:
    def teardown_method(self):
        pytest.xfail("late")

    def test_good(self):
        pass

    @pytest.mark.xfail(raises=KeyError)
    def test_bad(self):
        assert False


class TestEnd:
    @classmethod
    def teardown_class(cls):
        raise ValueError("end")

    def test_one(self):
        pass

    @pytest.mark.xfail
    def test_two(self):
        assert False


def test_between():
    pass


class TestEndPlain:
    @classmethod
    def teardown_class(cls):
        raise ValueError("end")

    @pytest.mark.xfail
    def test_one(self):
        assert False

    def test_two(self):
        pass


class TestSetup:
    def setup_method(self):
        raise ValueError("early")

    @pytest.mark.xfail
    def test_in_setup(self):
        pass

    def test_plain(self):
        pass


def teardown_module():
    pytest.skip("the end")

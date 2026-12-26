# SPDX-License-Identifier: MIT
import app
import pytest


@pytest.mark.slow
def test_slow():
    pass


@pytest.mark.slow
def test_slow_fails():
    assert app.half(2) == 2


def test_quick():
    pass


class TestWords:
    def test_quick_too(self):
        pass

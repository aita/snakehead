# SPDX-License-Identifier: MIT
import app
import pytest

pytestmark = [pytest.mark.slow, pytest.mark.parametrize("n", [2, 3])]


def test_a(n):
    assert app.half(n) == 1


class TestB:
    def test_b(self, n):
        assert n == 2

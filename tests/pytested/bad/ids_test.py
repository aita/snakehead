# SPDX-License-Identifier: MIT
import pytest


@pytest.mark.parametrize("a", [1, 2], ids=["x"])
def test_a(a):
    pass

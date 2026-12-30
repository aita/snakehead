# SPDX-License-Identifier: MIT
import pytest


@pytest.mark.parametrize("m", [1, 2])
def test_a(m=5):
    pass

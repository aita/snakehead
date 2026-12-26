# SPDX-License-Identifier: MIT
import pytest


@pytest.mark.parametrize("a", [1])
@pytest.mark.parametrize("a", [2])
def test_a(a):
    pass

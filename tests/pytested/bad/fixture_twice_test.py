# SPDX-License-Identifier: MIT
import pytest


@pytest.fixture
def x():
    return 1


y = pytest.fixture(x)


def test_x():
    pass

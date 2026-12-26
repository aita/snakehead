# SPDX-License-Identifier: MIT
import pytest


@pytest.fixture(scope="modul")
def x():
    return 1


def test_x():
    pass

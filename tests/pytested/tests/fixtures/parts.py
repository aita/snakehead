# SPDX-License-Identifier: MIT
"""What the conftest.py beside it imports, and the tests below too"""
import pytest

events = []


@pytest.fixture
def imported():
    return "imported"

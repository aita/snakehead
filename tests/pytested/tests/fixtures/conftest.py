# SPDX-License-Identifier: MIT
"""... and for those of this directory, one of them over one from above"""
import pytest

import parts
from parts import imported as brought


@pytest.fixture
def name(name):
    return name + "/fixtures"


@pytest.fixture(autouse=True)
def always(events):
    events.append("always")
    yield
    events.append("always left")


@pytest.fixture(scope="session")
def events():
    return parts.events


assert brought is not None

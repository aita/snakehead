# SPDX-License-Identifier: MIT
import pytest


@pytest.fixture
def name(name, greeting):
    return name + "/deep"


@pytest.fixture(scope="session")
def shop(shop):
    shop.append("deep")
    yield shop
    shop.remove("deep")

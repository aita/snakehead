# SPDX-License-Identifier: MIT
"""Fixtures for all the tests below"""
import pytest


@pytest.fixture(scope="session")
def shop():
    return ["shop"]


@pytest.fixture
def name():
    return "outer"


@pytest.fixture
def greeting(name):
    return "hello " + name

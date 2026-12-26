# SPDX-License-Identifier: MIT
"""Fixtures of three conftest.py files, and a module of the directory above"""
import parts


def test_shop(shop):
    assert shop == ["shop", "deep"]


def test_shop_not(shop):
    assert shop == ["shop"]


def test_module(events):
    assert events is parts.events and events[-1] == "always"


def test_recursive(name):
    assert name == "outer/fixtures/deep"

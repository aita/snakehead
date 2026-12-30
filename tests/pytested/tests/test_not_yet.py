# SPDX-License-Identifier: MIT
import app
import pytest


def test_tmp_path(tmp_path):
    assert tmp_path is not None


def test_warns():
    try:
        pytest.warns
    except AttributeError:
        raise AssertionError from None


def test_warns_not():
    try:
        pytest.warns
    except AttributeError:
        return
    raise AssertionError


def test_import():
    from pytest import importorskip

    assert importorskip is not None

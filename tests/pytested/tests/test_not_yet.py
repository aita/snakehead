# SPDX-License-Identifier: MIT
import app
import pytest


def test_monkeypatch(monkeypatch):
    assert monkeypatch is not None


@pytest.fixture
def patched(monkeypatch):
    return 1


@pytest.fixture(params=[1])
def with_params():
    return 1


def test_patched(patched):
    assert patched == 1


def test_log(capsys):
    app.warn("w")
    assert capsys.readouterr().err == ""


def test_params_not_used():
    pass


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

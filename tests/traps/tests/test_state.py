# SPDX-License-Identifier: MIT
import app


def test_second():
    assert app.bump() == 2


def test_third():
    assert app.bump() == 1

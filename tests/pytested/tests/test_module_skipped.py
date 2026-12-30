# SPDX-License-Identifier: MIT
import pytest

pytest.skip("none of it", allow_module_level=True)


def test_a():
    raise AssertionError

# SPDX-License-Identifier: MIT
def setup_module():
    raise ValueError("module")


def test_a():
    pass


class TestB:
    def test_b(self):
        pass

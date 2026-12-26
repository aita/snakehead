# SPDX-License-Identifier: MIT
def test_deep_is_visible(shop, brought):
    assert shop[-1] == "deep" and brought == "imported"

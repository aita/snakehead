# SPDX-License-Identifier: MIT
import app
import extra
import inv
from inv import _double
from util import box

test_data = [1, 2]


def test_box():
    assert box(3).grow().n == 4


def test_private():
    assert _double(4) == 8
    assert inv._unused(4) == 4


def test_total():
    assert inv.total([1, 2, 3]) == 12


def test_extra():
    assert extra.triple(2) == 6


def test_main():
    assert app.main(["x"]) is None


def test_variable():
    inv.set_limit(9)
    assert inv.LIMIT == 9


def test_raises():
    try:
        inv.boom(3)
    except ValueError as e:
        assert str(e) == "too big: 3"
    else:
        raise AssertionError("did not raise")


def test_fails():
    assert inv.total([1]) == 3


def test_raises_out():
    inv.boom(5)


def test_swallowed():
    try:
        inv.LIMIT = 5
    except AttributeError:
        pass


def test_probed():
    assert not hasattr(inv, "_unna" + "med")


def test_instance():
    b = inv.Box(1)
    try:
        b.other = 3
    except AttributeError:
        pass


def test_exits():
    raise SystemExit(0)


def test_fixture(tmp_path):
    pass


def test_yields():
    yield 1




class TestBox:
    def test_a(self):
        pass


test_made = lambda: 1


def helper():
    raise RuntimeError

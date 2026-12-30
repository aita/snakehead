# SPDX-License-Identifier: MIT
import shop


def test_total():
    c = shop.Cart()
    c.add(shop.Item("a", 3))
    assert c.total() == 6


def test_sort():
    xs = [3, 1, 2]
    shop.sort_in_place(xs)
    assert xs == [1, 2, 3], str(xs)


def test_gen():
    assert list(shop.countdown(3)) == [3, 2, 1]


def test_exc():
    try:
        shop.fail(4)
    except shop.ShopError as e:
        assert e.code == 4
        assert str(e) == "code 4"
    else:
        assert False


def test_point():
    assert shop.Point(1, 2) == shop.Point(1, 2)
    assert repr(shop.Point(1, 2)) == "Point(x=1, y=2)"
    assert shop.Item("a", 1) == shop.Item("a", 1)


def test_attr():
    assert shop.Cart()._secret == 3


def test_hidden():
    assert shop.Cart()._hidden() == 3


def test_counts():
    assert shop.counts(["a", "b", "a"]) == {"a": 2, "b": 1}


def test_private():
    assert shop._only_tests(1) == 2


def test_generic():
    assert shop.first([1]) == 1


def test_rate():
    assert shop.RATE == 2


def test_setvar():
    shop.RATE = 5
    try:
        c = shop.Cart()
        c.add(shop.Item("a", 3))
        assert c.total() == 15
    finally:
        shop.RATE = 2


def test_setfunc():
    old = shop.only_tests
    shop.only_tests = lambda n: 0
    try:
        assert shop.only_tests(3) == 0
    finally:
        shop.only_tests = old


def test_setmethod():
    old = shop.Cart.total
    shop.Cart.total = lambda self: 99
    try:
        assert shop.Cart().total() == 99
    finally:
        shop.Cart.total = old


def test_field():
    t = shop.Tally()
    assert t.words == {}


def test_method():
    assert shop.Tally().add("a") == {"a": 1}


def test_identity():
    s = shop.Slot(1)
    assert s is s
    assert s.at == 1
    assert shop.Slot(1) != s


def test_swallowed_method():
    try:
        shop.Tally().add("a")
    except TypeError:
        pass


def test_zero_division():
    shop.mean([])


def test_caught_in_typed_code():
    c = shop.Cart()
    c.add(None)
    try:
        c.total()
    except AttributeError as e:
        assert "price" in str(e)
    else:
        raise AssertionError


def test_callback():
    xs = [3, 1]
    assert sorted(xs, key=lambda x: shop.only_tests(x)) == [1, 3]


def test_nested():
    calls = []

    def note(n):
        calls.append(shop.only_tests(n))

    for n in shop.countdown(2):
        note(n)
    assert calls == [20, 10], str(calls)

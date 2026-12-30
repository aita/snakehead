# SPDX-License-Identifier: MIT
import app
import pytest

data = [(2, 1), (4, 2), (6, 4)]
both = pytest.mark.parametrize("a", [1, 2])


@pytest.mark.parametrize("n,half", data)
def test_text(n, half):
    assert app.half(n) == half


@pytest.mark.parametrize(["n", "half"], [[2, 1], (4, 1)])
def test_list(n, half):
    assert app.half(n) == half


@pytest.mark.parametrize("n", [1, 2.5, True, None, "a b", "é", "", b"x\xff", "a\nb", -3, "a-b", app.Color.RED, int, app.half, [1], {"k": 1}, (1, 2)])
def test_names(n):
    assert n is not None


@pytest.mark.parametrize("x", [0, 1])
@pytest.mark.parametrize("y", ["p", "q"])
def test_two(x, y):
    assert x == 0 or y == "q"


@pytest.mark.parametrize("n", [1, 2, 3], ids=["one", None, "three"])
def test_ids(n):
    assert n != 3


@pytest.mark.parametrize("n", [1, 2], ids=lambda v: f"<{v}>" if v == 1 else None)
def test_ids_function(n):
    assert n == 1


@pytest.mark.parametrize("a,b", [(1, "x"), (2, "y")], ids=str)
def test_ids_str(a, b):
    assert b == "x"


@pytest.mark.parametrize("n", [1, 1, 2, "2", "2"])
def test_same_names(n):
    assert n


@pytest.mark.parametrize("n", ["a", "a", "a0"])
def test_same_names_taken(n):
    assert n == "a"


@pytest.mark.parametrize("n", [pytest.param(1, id="first"), pytest.param(3, marks=pytest.mark.xfail), pytest.param(5, marks=[pytest.mark.skip(reason="five")]), pytest.param(7, id="last")])
def test_param(n):
    assert n == 1


@pytest.mark.parametrize("n", [])
def test_none(n):
    raise AssertionError


@both
def test_named_mark(a):
    assert a == 1


@pytest.mark.parametrize("n", [1])
def test_default(n, m=5):
    assert n + m == 6


@pytest.mark.parametrize("p", [("a", 1), ("b", 2)])
def test_one_name_of_tuples(p):
    assert p[0] == "a"


@pytest.mark.parametrize("cart,total", [(app.Cart(), 0.0), (app.Cart(), 1.0)])
def test_objects(cart, total):
    assert cart.total() == total

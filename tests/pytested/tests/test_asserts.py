"""An assert's sides are kept for its message: each is still evaluated once, in order, and the message only where it fails"""

seen = []


def say(x):
    seen.append(x)
    return x


class Odd:
    def __repr__(self):
        raise ValueError("no repr")


def test_once_and_in_order():
    del seen[:]
    assert say(1) < say(2), say("never")
    assert say([3]), say("never")
    assert seen == [1, 2, [3]]


def test_loop():
    n = 0
    for i in range(3):
        if i:
            assert i > 0
            n += 1
    assert n == 2


def test_repr_that_raises():
    assert Odd() == Odd()


def test_lists():
    assert say([1, 2]) == [1, 3]


def test_dicts():
    assert {"a": 1} == {"a": 2, "b": 3}, "said by the test"


def test_text():
    assert "hello" != "hello"

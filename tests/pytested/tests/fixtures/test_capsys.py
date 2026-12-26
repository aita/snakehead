# SPDX-License-Identifier: MIT
"""capsys: what the program and the test print"""
import app
import pytest


def test_out(capsys):
    app.say("hello")
    assert capsys.readouterr().out == "hello\n"


def test_out_not(capsys):
    app.say("hello")
    assert capsys.readouterr().out == "hello"


def test_both(capsys):
    app.say("a", loud=True)
    print("b", end="")
    out, err = capsys.readouterr()
    assert out == "a\nb" and err == "A!\n"


def test_both_not(capsys):
    app.say("a", loud=True)
    assert capsys.readouterr().err == ""


def test_read_twice(capsys):
    app.say("a")
    first = capsys.readouterr()
    app.say("b")
    assert first == ("a\n", "") and capsys.readouterr() == ("b\n", "") and capsys.readouterr() == ("", "")


def test_unread(capsys):
    app.say("nobody asks")


def test_new_for_each(capsys):
    assert capsys.readouterr().out == ""


def test_disabled(capsys):
    app.say("a")
    with capsys.disabled():
        app.say("shown")
    app.say("b")
    assert capsys.readouterr().out == "a\nb\n"


def test_disabled_not(capsys):
    with capsys.disabled():
        app.say("shown")
    assert capsys.readouterr().out == "shown\n"


@pytest.fixture
def printed(capsys):
    app.say("in the fixture")
    return capsys


def test_through_a_fixture(printed, capsys):
    app.say("in the test")
    assert printed is capsys and capsys.readouterr().out == "in the fixture\nin the test\n"


def test_unicode(capsys):
    app.say("h\u00e9\u20ac \U0001f600\0x")
    assert capsys.readouterr().out == "h\u00e9\u20ac \U0001f600\0x\n"


def test_raises_between(capsys):
    app.say("a")
    with pytest.raises(ValueError):
        app.half(1)
    out = capsys.readouterr().out
    assert out == "a\n"
    app.half(3)


def test_as_named(capsys):
    app.say("x", loud=True)
    r = capsys.readouterr()
    assert (r.out, r.err) == ("x\n", "X!\n") and len(r) == 2 and r[0] == "x\n"

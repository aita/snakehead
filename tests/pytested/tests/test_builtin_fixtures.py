import sys
from pathlib import Path

import pytest

import app


def test_capsys(capsys):
    print("one")
    print("two", file=sys.stderr)
    assert capsys.readouterr() == ("one\n", "two\n")
    sys.stdout.write("three")
    got = capsys.readouterr()
    assert (got.out, got.err) == ("three", "")


def test_capsys_not_so(capsys):
    print("one")
    assert capsys.readouterr().out == ""


def test_tmp_path(tmp_path):
    assert tmp_path.is_dir()
    assert list(tmp_path.iterdir()) == []
    (tmp_path / "f").write_text("x")
    assert (tmp_path / "f").read_text() == "x"


def test_tmp_path_is_new(tmp_path):
    assert list(tmp_path.iterdir()) == []
    assert tmp_path.name == "test_tmp_path_is_new0"


def test_program_writes(tmp_path, capsys):
    (tmp_path / "n").write_text("abc")
    assert app.say_length((tmp_path / "n").read_text()) == 3
    assert capsys.readouterr().out == "saved 3\n"


class TestOver:
    @pytest.fixture
    def tmp_path(self, tmp_path):
        (tmp_path / "given").write_text("")
        return tmp_path

    def test_over_the_builtin(self, tmp_path):
        assert (tmp_path / "given").exists()

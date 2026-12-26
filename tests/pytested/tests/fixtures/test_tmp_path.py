# SPDX-License-Identifier: MIT
"""tmp_path: a directory of the test's own"""
import app
import pytest

seen = []


def test_file(tmp_path):
    assert app.save(tmp_path / "a.txt", "four") == 4
    assert (tmp_path / "a.txt").read_text() == "four"


def test_file_not(tmp_path):
    assert app.save(tmp_path / "a.txt", "four") == 5


def test_empty(tmp_path):
    seen.append(str(tmp_path))
    assert tmp_path.is_dir() and list(tmp_path.iterdir()) == []


def test_another(tmp_path):
    assert str(tmp_path) != seen[0] and tmp_path.parent.name != ""


def test_name(tmp_path):
    assert tmp_path.name == "test_name0"


@pytest.mark.parametrize("n", [1, 2])
def test_with_a_parameter(tmp_path, n):
    assert tmp_path.name == f"test_with_a_parameter_{n}_0"


def test_a_name_that_is_longer_than_that(tmp_path):
    assert tmp_path.name == "test_a_name_that_is_longer_tha0"


class TestSame:
    def test_name(self, tmp_path):
        assert tmp_path.name == "test_name1"


@pytest.fixture
def config(tmp_path):
    path = tmp_path / "sub"
    path.mkdir()
    (path / "c").write_text("1")
    return path


def test_through_a_fixture(config, tmp_path):
    assert config.parent == tmp_path and (config / "c").read_text() == "1"

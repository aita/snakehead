# SPDX-License-Identifier: MIT
"""A program that opens files: io.open has overloads, which the module that is given to the tests' modules may not name as a value."""

from pathlib import Path


def lines(path: str) -> int:
    with open(path) as f:
        return len(f.readlines())


def test_lines(tmp_path: Path) -> None:
    p = tmp_path / "a"
    p.write_text("a\nb\n")
    assert lines(str(p)) == 2
    with open(p, "rb") as f:
        assert f.read() == b"a\nb\n"

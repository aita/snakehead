import collections
import io
import json
import os
import pathlib
import re
import tempfile


def test_standard_modules():
    assert re.match("a+", "aa") and not re.match("b", "a")
    assert json.dumps({"a": [1]}) == '{"a": [1]}'
    assert os.path.join("a", "b") == "a" + os.sep + "b"
    assert collections.Counter("aab")["a"] == 2
    out = io.StringIO()
    print("x", file=out)
    assert out.getvalue() == "x\n"
    with tempfile.TemporaryDirectory() as d:
        (pathlib.Path(d) / "f").write_text("q")
        assert (pathlib.Path(d) / "f").read_text() == "q"


def test_not_so():
    assert re.match("b", "a")

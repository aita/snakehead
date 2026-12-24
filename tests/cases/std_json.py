# SPDX-License-Identifier: MIT
"""json from typed code: loads() gives an Any, which isinstance() narrows; dumps() takes one
(CPython's own tests of it are run by tests/cpython_lib_test.py)."""
import json
from json import JSONDecodeError
from typing import Any


def total(x: Any) -> float:
    if isinstance(x, bool):
        return 0.0
    if isinstance(x, int):
        return float(x)
    if isinstance(x, float):
        return x
    if isinstance(x, list):
        return sum([total(y) for y in x], 0.0)
    if isinstance(x, dict):
        return sum([total(y) for y in x.values()], 0.0)
    return 0.0


def main() -> None:
    text = '{"name": "caf\\u00e9 \\ud83d\\ude00", "n": [1, -2.5, 1e3, true, null], "o": {"big": 123456789012345678901234567890}}'
    v = json.loads(text)
    print(total(v))
    print(json.dumps(v))
    print(json.dumps(v, ensure_ascii=False, sort_keys=True))
    print(json.dumps(v, indent=2, separators=(",", ": ")))
    if isinstance(v, dict):
        v["extra"] = ["a\tb", '"q"', 0.1, {}, []]
        print(json.dumps(v["extra"]), json.dumps(v, indent="\t") == json.dumps(json.loads(json.dumps(v)), indent="\t"))
    for bad in ["", "[1, 2", "[1,]", '{"a" 1}', '{"é": tru}', '"\\x"', '"a\nb"', "1 2", '"\\u00"', '"\\ud800\\u12"', "[1\n, x]", '{"a": 1,}', "\ufeff1"]:
        try:
            json.loads(bad)
            print("no error")
        except JSONDecodeError as e:
            print(repr(bad), "->", e, "|", e.msg, e.pos, e.lineno, e.colno)
    # texts of other characters than ASCII, with an escape first, last and between
    wide = '{"名前": "日本", "é": ["\\n日", "日\\n", "日\\n本\\u00e9", "", "\\\\"], "名前 ": "a", "n": [12, -0.5e1]} '
    print(json.dumps(json.loads(wide), ensure_ascii=False), json.dumps(json.loads(wide)))
    for bad in ['["日", ]', '["日", x]', '{"日": }', '{"日": -}', "[-]", "[tru]", '["日\\q"]', '"日']:
        try:
            json.loads(bad)
            print("no error")
        except JSONDecodeError as e:
            print(repr(bad), "->", e, "|", e.pos)
    loop: list[Any] = []
    loop.append(loop)
    try:
        json.dumps(loop)
    except ValueError as e:
        print(e)
    try:
        json.dumps(float("nan"), allow_nan=False)
    except ValueError as e:
        print(e)
    print(json.dumps([float("inf"), float("nan")]), json.dumps("\u2028\x7f"), json.dumps("\u2028\x7f", ensure_ascii=False))


if __name__ == "__main__":
    main()

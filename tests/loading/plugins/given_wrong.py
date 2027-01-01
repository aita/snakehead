# SPDX-License-Identifier: MIT
"""What a dict that typed code holds does not take (GIVEN_WRONG in tests/loading_test.py)."""
import given_dicts as api


def attempt(name, f):
    try:
        print(name, f())
    except (TypeError, KeyError) as e:
        print(name, type(e).__name__, e)


def put(d, k, v):
    d[k] = v


def main():
    import given_api

    for name in ("unique", "Box"):
        print(getattr(given_api, name, "none"))
        try:
            print(given_api.unique if name == "unique" else given_api.Box)
        except AttributeError as e:
            print(e)
    attempt("value", lambda: api.total({"a": "x"}))
    attempt("key", lambda: api.total({1: 2}))
    attempt("list", lambda: api.total([1]))
    attempt("none", lambda: api.total(None))
    s = api.Store()
    attempt("stock", lambda: put(s.stock, "a", "x"))
    attempt("stock key", lambda: put(s.stock, 1, 1))
    attempt("items", lambda: put(s.items, "a", 5))
    attempt("tags", lambda: put(s.tags, "a", [5]))
    attempt("update", lambda: s.stock.update(z="no"))
    attempt("setdefault", lambda: s.stock.setdefault("z", None))
    s.show()
    mine = ["b"]
    s.tags["a"] = mine
    attempt("append", lambda: s.tags["a"].append(5))
    attempt("changed inside", lambda: s.change_tags({"a": ["b"]}))
    m = {"a": 1}
    s.keep(m)
    attempt("kept", lambda: put(m, "b", "x"))
    attempt("nested", lambda: api.nested({"a": {"b": "c"}}))
    t = api.tabled()
    attempt("nested put", lambda: put(t["p"], "z", "bad"))
    attempt("nested read", lambda: api.nested(t))
    s.show()

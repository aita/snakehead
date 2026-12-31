# SPDX-License-Identifier: MIT
"""Anything goes into a container that has no hint."""
import open_api as api


def attempt(what, f):
    try:
        f()
    except Exception as e:
        print(what, type(e).__name__, e)


def main():
    api.register("one", 1)
    attempt("registry", lambda: api.registry.update({"two": "x"}))
    attempt("registry item", lambda: api.registry.__setitem__("three", [1]))
    attempt("registry key", lambda: api.registry.__setitem__(4, 1))
    attempt("names", lambda: api.names.append(5))
    attempt("pairs", lambda: api.pairs.append("p"))
    attempt("seen", lambda: api.seen.add(3))
    attempt("nested2", lambda: api.nested.__setitem__("b", 2))
    attempt("items", lambda: api.store.items.append("i"))
    attempt("by", lambda: api.store.by.__setitem__("b", "v"))
    attempt("kinds", lambda: api.Store.kinds.append(1))
    attempt("table", lambda: api.Store.table.__setitem__("b", "v"))
    attempt("count", lambda: setattr(api, "count", "s"))
    attempt("label", lambda: setattr(api, "label", 3))
    attempt("whole", lambda: setattr(api, "registry", {1: "a", **api.registry}))
    print(api.rows())
    api.show()

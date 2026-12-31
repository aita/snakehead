# SPDX-License-Identifier: MIT
"""Values of other types than the program's containers have."""
import strict_api as api


def attempt(what, f):
    try:
        f()
        print(what, "ok")
    except TypeError:
        print(what, "TypeError")


def main():
    attempt("same type", lambda: api.names.append("b"))
    attempt("names", lambda: api.names.append(5))
    attempt("table", lambda: api.table.__setitem__("b", "v"))
    attempt("hinted", lambda: api.hinted.append("s"))
    attempt("items", lambda: api.store.items.append("s"))

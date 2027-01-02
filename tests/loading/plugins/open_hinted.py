# SPDX-License-Identifier: MIT
"""... and into one that has a hint; and hints of parameters, results and fields, which say nothing in python mode."""
import open_api as api


def attempt(what, f):
    try:
        f()
    except Exception as e:
        print(what, type(e).__name__, e)


def main():
    attempt("hinted", lambda: api.hinted.__setitem__("a", "v"))
    attempt("cells", lambda: api.row.cells.append("c"))
    attempt("row names", lambda: api.row.names.__setitem__(1, 1))
    attempt("row", lambda: print(api.Row(["z"], {2: 3})))
    print(api.rows(), api.hinted)
    attempt("register", lambda: api.register(5, "v"))
    attempt("total", lambda: print(api.total("abc"), api.total(["x", None])))
    attempt("add", lambda: api.Store().add(1, None))
    attempt("result", lambda: print(api.doubled(2), api.doubled("ab"), api.doubled(1.5), api.Later(n="n").n))
    print(api.registry)

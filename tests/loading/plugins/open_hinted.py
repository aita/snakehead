# SPDX-License-Identifier: MIT
"""... and into one that has a hint, with open in [exports]."""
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

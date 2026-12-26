# SPDX-License-Identifier: MIT
# The splits of a return of two items that ruff makes and snakehead fmt does not yet (fmt_test.py, KNOWN)
def first_item(t):
    return list(csv.reader(t.splitlines(), delimiter=delimiter)), aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa


def last_subscript(t):
    return aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa, table[bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb]


def last_parenthesized(t):
    return aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa, (aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa + bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb)


def last_method_chain(t):
    return x.y.zzzzzzzzzzzzzzzzzz(aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa).w(), bbbbbbbbbbbbbbbbbbbbbbbbbbb

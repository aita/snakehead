# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""a, *b = v where v reads a name whose own statement is what stops the module's first check."""


def parts(s):
    out = []
    n = 1
    n = "|"
    for piece in s.split(n) + [n]:
        word, *rest = piece[1:-1].split()
        out.append([word, rest])
        if len(out) == 2:
            break
    return out


print(parts("{a b c}|{d}|"))

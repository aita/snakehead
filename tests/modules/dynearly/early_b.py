# SPDX-License-Identifier: MIT
# snakehead: mode=python
import early_a

out = []


def run(f):
    try:
        out.append(f())
    except NameError as e:
        out.append(str(e))


run(early_a.reads)
run(early_a.Box().show)

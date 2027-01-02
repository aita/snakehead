# SPDX-License-Identifier: MIT
# snakehead: mode=python
import sys


def leave(x):
    try:
        sys.exit(x)
    except SystemExit as e:
        print(repr(e.code), e.args)


for v in (0, 3, None, "text", True, 2.5, [1]):
    leave(v)
sys.exit({"code": 4}["code"])

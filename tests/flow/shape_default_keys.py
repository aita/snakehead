# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A defaultdict's keys are those it was read with too (Flow: under_key), whatever the other rules let go
from collections import defaultdict


def groups(words):
    by = defaultdict(list)
    for w in words:
        by[len(w)].append(w)
    for k, v in sorted(by.items()):
        print(k + 1, v)
    return by


print(len(groups(["a", "bb", "a"])))

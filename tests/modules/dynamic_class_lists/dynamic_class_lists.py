# SPDX-License-Identifier: MIT
# snakehead: mode=python
import class_lists
def first(x): return x[0]
print(first(class_lists.KINDS)(3).n, class_lists.KINDS, first(class_lists.kinds()), first(first(class_lists.PAIRS)), class_lists.A in class_lists.KINDS, class_lists.KINDS == [class_lists.A, class_lists.B])
for k in class_lists.KINDS: print(k(2).n)
print(class_lists.TABLE["a"])

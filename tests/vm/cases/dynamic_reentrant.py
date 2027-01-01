# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A dataclass of a function whose default is `...`, and a group of groupby() whose comparison takes from it."""
from dataclasses import dataclass

def test_recursive_eq():

    @dataclass
    class C:
        recursive: object = ...
    c = C()
    c.recursive = c
    if not c == c:
        print('CHECK', 2710, 'assertEqual')
test_recursive_eq()

import itertools

class TestBasicOps:

    def test_grouper_reentrant_eq_does_not_crash(self):
        grouper_iter = None

        class Key:
            __hash__ = None

            def __init__(self, do_advance):
                self.do_advance = do_advance

            def __eq__(self, other):
                nonlocal grouper_iter
                if self.do_advance:
                    self.do_advance = False
                    if grouper_iter is not None:
                        try:
                            next(grouper_iter)
                        except StopIteration:
                            pass
                    return NotImplemented
                return True

        def keyfunc(element):
            if element == 0:
                return Key(do_advance=True)
            return Key(do_advance=False)
        g = itertools.groupby(range(4), keyfunc)
        key, grouper_iter = next(g)
        items = list(grouper_iter)
        if not len(items) == 1:
            print('CHECK', 787, 'assertEqual')
_case = TestBasicOps()
_case.test_grouper_reentrant_eq_does_not_crash()
print('done')


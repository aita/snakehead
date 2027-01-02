# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What the tests of the ported modules use of CPython's test.support."""


class _Context:
    def __enter__(self):
        return self

    def __exit__(self, kind, e, tb):
        return False


def infinite_recursion(max_depth=None):
    return _Context()


def exceeds_recursion_limit():
    return 200_000


def gc_collect():
    pass


def absent(name, *args):
    raise NotImplementedError(name)


class swap_attr:
    pass

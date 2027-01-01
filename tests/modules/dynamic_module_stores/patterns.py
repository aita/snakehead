# snakehead: mode=python
"""A module that uses re, imported while its functions are others."""

import re

WORD = re.compile("[a-z]+", re.IGNORECASE)


def all_of(text):
    return WORD.findall(text), re.compile("dog$", re.I | re.M).search(text).start()


def first_of(text):
    return re.search(r"\w+", text).group()

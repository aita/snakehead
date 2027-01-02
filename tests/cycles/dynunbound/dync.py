# snakehead: mode=python
"""Imports dync_reads, which reads X before it is bound."""


def f():
    return X


def g():
    return X + 1


import dync_reads

X = "s"

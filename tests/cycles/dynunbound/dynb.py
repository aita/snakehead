# snakehead: mode=python
"""Imports dynb_reads, which reads X before it is bound."""


def f():
    return X


def g():
    return X + 1


import dynb_reads

X = 5
X = "a"
X = [X]
